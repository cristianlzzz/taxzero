-- Fecha de inicio del evento en los datos del grupo (puede ser distinta a la llegada oficial:
-- el grupo llega el 25 y el evento empieza el 27).
-- No borra ni cambia datos: agrega una columna vacía para los grupos que ya existen y agrega
-- versiones nuevas del alta y de la edición del grupo que la reciben.
-- Las versiones anteriores de esas dos funciones se dejan tal cual para que la página siga
-- funcionando mientras se publica el cambio.
-- Correr en el SQL Editor de Supabase ANTES de fusionar el cambio en la página.

begin;

alter table grupos add column if not exists inicio_evento date;

-- Alta del grupo con fecha de inicio del evento (obligatoria, dentro de la estancia oficial).
create or replace function crear_grupo(
  p_nombre text, p_empresa text, p_contacto text, p_codigo_opera text,
  p_llegada date, p_salida date, p_inicio_evento date, p_estimados integer
) returns uuid
language plpgsql security definer set search_path = public as $$
declare p perfiles; g_id uuid;
begin
  p := exigir_rol('grupos', 'admin');
  if p_llegada < hoy_hotel() then
    raise exception 'La llegada no puede ser anterior a hoy.' using errcode = 'P0001';
  end if;
  if p_inicio_evento is null then
    raise exception 'Escribe la fecha de inicio del evento.' using errcode = 'P0001';
  end if;
  if p_inicio_evento < p_llegada or p_inicio_evento > p_salida then
    raise exception 'El inicio del evento debe estar entre la llegada y la salida oficiales.' using errcode = 'P0001';
  end if;
  insert into grupos (nombre, empresa, contacto, codigo_opera, llegada, salida, inicio_evento, estimados, creado_por)
  values (trim(p_nombre), trim(p_empresa), nullif(trim(p_contacto), ''), nullif(upper(trim(p_codigo_opera)), ''),
          p_llegada, p_salida, p_inicio_evento, p_estimados, p.id)
  returning id into g_id;
  perform anotar(p, null, g_id, 'Alta del grupo');
  return g_id;
end $$;

-- Edición del grupo con fecha de inicio del evento. Mismas reglas que antes, más:
--  * Los grupos dados de alta antes de este cambio no tienen la fecha: se puede capturar.
--    Una vez capturada ya no se puede dejar vacía.
--  * Debe estar entre la llegada y la salida oficiales.
--  * Si el grupo ya tiene expedientes cerrados, una fecha ya capturada queda fija como las
--    fechas de estancia.
create or replace function editar_grupo(
  p_grupo uuid, p_nombre text, p_empresa text, p_contacto text, p_codigo_opera text,
  p_llegada date, p_salida date, p_inicio_evento date, p_estimados integer, p_motivo text
) returns integer
language plpgsql security definer set search_path = public as $$
declare
  p perfiles; g grupos;
  v_nombre text := trim(coalesce(p_nombre, ''));
  v_empresa text := trim(coalesce(p_empresa, ''));
  v_contacto text := nullif(trim(coalesce(p_contacto, '')), '');
  v_codigo text := nullif(upper(trim(coalesce(p_codigo_opera, ''))), '');
  v_motivo text := trim(coalesce(p_motivo, ''));
  cambios text[] := '{}';
  c text;
  fmt constant text := 'DD/MM/YYYY';
begin
  p := exigir_rol('grupos', 'admin');
  select * into g from grupos where id = p_grupo for update;
  if g.id is null then raise exception 'El grupo no existe.' using errcode = 'P0002'; end if;
  if length(v_motivo) < 3 then raise exception 'Escribe el motivo del cambio.' using errcode = 'P0001'; end if;
  if length(v_nombre) < 2 or length(v_empresa) < 1 or p_llegada is null or p_salida is null then
    raise exception 'Llena nombre, empresa, llegada y salida.' using errcode = 'P0001';
  end if;
  if p_salida < p_llegada then raise exception 'La salida no puede ser antes de la llegada.' using errcode = 'P0001'; end if;
  if g.inicio_evento is not null and p_inicio_evento is null then
    raise exception 'Escribe la fecha de inicio del evento.' using errcode = 'P0001';
  end if;
  if p_inicio_evento is not null and (p_inicio_evento < p_llegada or p_inicio_evento > p_salida) then
    raise exception 'El inicio del evento debe estar entre la llegada y la salida oficiales.' using errcode = 'P0001';
  end if;

  if (v_empresa is distinct from g.empresa or p_llegada is distinct from g.llegada or p_salida is distinct from g.salida
      or (g.inicio_evento is not null and p_inicio_evento is distinct from g.inicio_evento))
     and exists (select 1 from expedientes where grupo_id = g.id and estado = 'cerrado') then
    raise exception 'Este grupo ya tiene expedientes cerrados por Impuestos: la empresa y las fechas ya no se pueden cambiar. Si hay un error, Impuestos debe reabrir esos expedientes primero.'
      using errcode = 'P0001';
  end if;
  if p_llegada is distinct from g.llegada and g.llegada > hoy_hotel() and p_llegada < hoy_hotel() then
    raise exception 'La llegada no puede ser anterior a hoy.' using errcode = 'P0001';
  end if;

  if v_nombre is distinct from g.nombre then
    cambios := cambios || format('Cambió el nombre del grupo: «%s» → «%s»', g.nombre, v_nombre);
  end if;
  if v_empresa is distinct from g.empresa then
    cambios := cambios || format('Cambió la empresa: «%s» → «%s»', g.empresa, v_empresa);
  end if;
  if v_contacto is distinct from g.contacto then
    cambios := cambios || format('Cambió el contacto: «%s» → «%s»', coalesce(g.contacto, 'sin capturar'), coalesce(v_contacto, 'sin capturar'));
  end if;
  if v_codigo is distinct from g.codigo_opera then
    cambios := cambios || format('Cambió el código de grupo en Opera: «%s» → «%s»', coalesce(g.codigo_opera, 'sin capturar'), coalesce(v_codigo, 'sin capturar'));
  end if;
  if p_llegada is distinct from g.llegada then
    cambios := cambios || format('Cambió la llegada oficial: %s → %s', to_char(g.llegada, fmt), to_char(p_llegada, fmt));
  end if;
  if p_salida is distinct from g.salida then
    cambios := cambios || format('Cambió la salida oficial: %s → %s', to_char(g.salida, fmt), to_char(p_salida, fmt));
  end if;
  if p_inicio_evento is distinct from g.inicio_evento then
    cambios := cambios || format('Cambió el inicio del evento: %s → %s', coalesce(to_char(g.inicio_evento, fmt), 'sin capturar'), to_char(p_inicio_evento, fmt));
  end if;
  if p_estimados is distinct from g.estimados then
    cambios := cambios || format('Cambió los huéspedes estimados: %s → %s', coalesce(g.estimados::text, 'sin capturar'), coalesce(p_estimados::text, 'sin capturar'));
  end if;

  if cardinality(cambios) = 0 then
    raise exception 'No cambiaste ningún dato.' using errcode = 'P0001';
  end if;

  update grupos set nombre = v_nombre, empresa = v_empresa, contacto = v_contacto, codigo_opera = v_codigo,
                    llegada = p_llegada, salida = p_salida, inicio_evento = p_inicio_evento, estimados = p_estimados
   where id = g.id;
  foreach c in array cambios loop
    perform anotar(p, null, g.id, c, v_motivo);
  end loop;
  return cardinality(cambios);
end $$;

revoke execute on function crear_grupo(text, text, text, text, date, date, date, integer),
  editar_grupo(uuid, text, text, text, text, date, date, date, integer, text) from public, anon;
grant execute on function crear_grupo(text, text, text, text, date, date, date, integer),
  editar_grupo(uuid, text, text, text, text, date, date, date, integer, text) to authenticated;

commit;
