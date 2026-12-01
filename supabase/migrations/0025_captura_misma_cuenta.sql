-- Una sola cuenta para tablero y captura: Front Desk y Administración pueden abrir la
-- pantalla de captura con su propia cuenta (además de las cuentas de estación iPad, que
-- siguen funcionando igual). El código QR sigue siendo de un solo uso y vence a los 15 min;
-- la captura queda ligada a la cuenta que la abrió y la bitácora guarda su nombre y área.
-- No borra ni cambia datos: solo reemplaza funciones existentes con la misma firma.

create or replace function iniciar_captura(p_codigo text)
returns table (
  expediente_id uuid, folio integer, nombre text, apellidos text, grupo text,
  pasos tipo_doc[], vence_en timestamptz, opcionales tipo_doc[]
)
language plpgsql security definer set search_path = public as $$
declare p perfiles; c codigos_captura; e expedientes; pas tipo_doc[]; opc tipo_doc[] := '{}';
begin
  p := exigir_rol('ipad', 'frontdesk', 'admin');
  select * into c from codigos_captura k where k.codigo = upper(trim(p_codigo)) for update;
  if c.codigo is null then
    raise exception 'CODIGO_NO_EXISTE' using errcode = 'P0001';
  end if;
  if c.usado_en is not null then
    raise exception 'CODIGO_USADO' using errcode = 'P0001';
  end if;
  if c.vence_en <= now() then
    raise exception 'CODIGO_VENCIDO' using errcode = 'P0001';
  end if;
  select * into e from expedientes x where x.id = c.expediente_id for update;
  if e.estado not in ('pendiente', 'incompleta') then
    raise exception 'CODIGO_SIN_CAPTURA' using errcode = 'P0001';
  end if;
  if cardinality(e.recapturar) > 0 then
    pas := e.recapturar;
  elsif e.estado = 'incompleta' then
    select array_agg(t) into pas from unnest(docs_requeridos()) t
     where not exists (select 1 from documentos d where d.expediente_id = e.id and d.tipo = t);
  end if;
  if pas is null or cardinality(pas) = 0 then
    pas := docs_requeridos();
  end if;
  if not ('constancia'::tipo_doc = any (pas))
     and not exists (select 1 from documentos d where d.expediente_id = e.id and d.tipo = 'constancia') then
    opc := array['constancia']::tipo_doc[];
  end if;
  update codigos_captura k set usado_en = now(), usado_por = p.id, pasos = pas where k.codigo = c.codigo;
  perform anotar(p, e.id, e.grupo_id,
    case when p.rol = 'ipad' then 'Código QR escaneado en la estación de captura'
         else 'Abrió la captura de documentos con su propia cuenta' end);
  return query
    select e.id, e.folio, e.nombre, e.apellidos, g.nombre, pas, c.vence_en, opc
    from grupos g where g.id = e.grupo_id;
end $$;

create or replace function aviso_huesped(p_codigo text, p_acepta boolean, p_version text) returns void
language plpgsql security definer set search_path = public as $$
declare p perfiles; c codigos_captura; e expedientes; v text := trim(coalesce(p_version, ''));
begin
  p := exigir_rol('ipad', 'frontdesk', 'admin');
  select * into c from codigos_captura k where k.codigo = p_codigo for update;
  if c.codigo is null or c.usado_por is distinct from p.id then
    raise exception 'Esta captura se abrió con otra cuenta. Pide a Front Desk un código nuevo.' using errcode = '42501';
  end if;
  if c.finalizado_en is not null then raise exception 'CAPTURA_CERRADA' using errcode = 'P0001'; end if;
  if v = '' or length(v) > 40 then raise exception 'Versión del aviso inválida.' using errcode = 'P0001'; end if;
  select * into e from expedientes where id = c.expediente_id;
  if p_acepta then
    if c.aviso_aceptado_en is not null then return; end if;
    update codigos_captura k set aviso_aceptado_en = now(), aviso_version = v where k.codigo = c.codigo;
    perform anotar(p, e.id, e.grupo_id, 'El huésped aceptó el aviso de privacidad en la pantalla de captura (versión ' || v || ')');
  else
    perform anotar(p, e.id, e.grupo_id, 'El huésped no aceptó el aviso de privacidad; no se tomaron fotos (versión ' || v || ')');
  end if;
end $$;

create or replace function puede_subir_documento(p_ruta text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1
    from codigos_captura k
    join perfiles p on p.id = auth.uid() and p.activo and p.rol in ('ipad', 'frontdesk', 'admin')
    where k.usado_por = auth.uid()
      and k.finalizado_en is null
      and k.aviso_aceptado_en is not null
      and k.vence_en > now() - interval '1 minute'
      and split_part(p_ruta, '/', 1) = 'exp'
      and split_part(p_ruta, '/', 2) = k.expediente_id::text
  )
$$;


create or replace function registrar_documento(
  p_codigo text, p_tipo tipo_doc, p_ruta text, p_fmm_tipo tipo_fmm,
  p_bytes integer, p_ancho integer, p_alto integer, p_nitidez numeric,
  p_calidad text[], p_calidad_motivo text
) returns integer
language plpgsql security definer set search_path = public as $$
declare p perfiles; c codigos_captura; v integer; g uuid; cal text[]; mot text;
begin
  p := exigir_rol('ipad', 'frontdesk', 'admin');
  cal := array(select distinct x from unnest(coalesce(p_calidad, '{}')) x order by x);
  if exists (select 1 from unnest(cal) x where etiqueta_calidad(x) is null) then
    raise exception 'Aviso de calidad inválido.' using errcode = 'P0001';
  end if;
  mot := nullif(left(trim(coalesce(p_calidad_motivo, '')), 300), '');
  if cardinality(cal) > 0 and mot is null then
    raise exception 'Escribe por qué se guarda la foto con aviso de calidad.' using errcode = 'P0001';
  end if;
  select * into c from codigos_captura k where k.codigo = p_codigo for update;
  if c.codigo is null or c.usado_por is distinct from p.id then
    raise exception 'Esta captura se abrió con otra cuenta. Pide a Front Desk un código nuevo.' using errcode = '42501';
  end if;
  if c.finalizado_en is not null then
    raise exception 'CAPTURA_CERRADA' using errcode = 'P0001';
  end if;
  if c.aviso_aceptado_en is null then
    raise exception 'AVISO_PENDIENTE' using errcode = 'P0001';
  end if;
  if c.vence_en <= now() - interval '1 minute' then
    raise exception 'CODIGO_VENCIDO' using errcode = 'P0001';
  end if;
  -- El gafete o constancia siempre se puede agregar (es opcional).
  if not (p_tipo = any (c.pasos)) and p_tipo <> 'constancia' then
    raise exception 'Ese documento no se pidió en esta captura.' using errcode = 'P0001';
  end if;
  if split_part(p_ruta, '/', 2) <> c.expediente_id::text then
    raise exception 'Ruta de documento inválida.' using errcode = 'P0001';
  end if;
  select coalesce(max(version), 0) + 1 into v
    from documentos where expediente_id = c.expediente_id and tipo = p_tipo;
  insert into documentos (expediente_id, tipo, version, ruta, fmm_tipo, bytes, ancho, alto, nitidez, codigo,
                          capturado_por, capturado_por_nombre, calidad, calidad_motivo)
  values (c.expediente_id, p_tipo, v, p_ruta,
          case when p_tipo = 'fmm' then coalesce(p_fmm_tipo, 'fmm') end,
          p_bytes, p_ancho, p_alto, p_nitidez, c.codigo, p.id, p.nombre,
          case when cardinality(cal) > 0 then cal end,
          case when cardinality(cal) > 0 then mot end);
  if cardinality(cal) > 0 then
    select grupo_id into g from expedientes where id = c.expediente_id;
    perform anotar(p, c.expediente_id, g,
      'Guardó la foto de ' || etiqueta_doc(p_tipo) || ' (versión ' || v || ') con aviso de calidad: '
        || (select string_agg(etiqueta_calidad(x), ', ') from unnest(cal) x),
      mot);
  end if;
  return v;
end $$;

create or replace function finalizar_captura(p_codigo text)
returns table (estado estado_exp, faltan tipo_doc[])
language plpgsql security definer set search_path = public as $$
declare p perfiles; c codigos_captura;
begin
  p := exigir_rol('ipad', 'frontdesk', 'admin');
  select * into c from codigos_captura k where k.codigo = p_codigo for update;
  if c.codigo is null or c.usado_por is distinct from p.id then
    raise exception 'Esta captura se abrió con otra cuenta. Pide a Front Desk un código nuevo.' using errcode = '42501';
  end if;
  if c.finalizado_en is not null then
    -- ya se cerró (por ejemplo, venció): se devuelve cómo quedó
    return query
      select x.estado, x.recapturar from expedientes x where x.id = c.expediente_id;
    return;
  end if;
  return query select * from cerrar_captura(c, p, c.vence_en <= now());
end $$;
