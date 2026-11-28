-- Administración puede ver y editar todo lo del grupo: monto de devolución, documentos
-- y folio de cuenta maestra de Crédito; facturas, verificación y riesgo de Impuestos.
-- Solo cambia quién tiene permiso; las funciones hacen lo mismo que antes.

create or replace function registrar_monto(p_grupo uuid, p_valor text, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare p perfiles; v text := trim(coalesce(p_valor, ''));
begin
  p := exigir_rol('credito','admin');
  if not exists (select 1 from grupos where id = p_grupo) then
    raise exception 'El grupo no existe.' using errcode = 'P0002';
  end if;
  if v = '' then raise exception 'Escribe el monto.' using errcode = 'P0001'; end if;
  if length(trim(coalesce(p_nota, ''))) < 3 then
    raise exception 'Escribe quién autorizó y la referencia.' using errcode = 'P0001';
  end if;
  if v !~* '^usd' then v := 'USD ' || v; end if;
  insert into montos_grupo (grupo_id, valor, nota, registrado_por, registrado_por_nombre)
  values (p_grupo, v, trim(p_nota), p.id, p.nombre);
  perform anotar(p, null, p_grupo, 'Registró monto final de devolución: ' || v, trim(p_nota));
end $$;

create or replace function marcar_verificacion(p_grupo uuid, p_punto integer, p_marcado boolean) returns void
language plpgsql security definer set search_path = public as $$
declare p perfiles;
begin
  p := exigir_rol('impuestos','admin');
  if not exists (select 1 from grupos where id = p_grupo) then
    raise exception 'El grupo no existe.' using errcode = 'P0002';
  end if;
  if p_punto is null or p_punto not between 1 and 10 then
    raise exception 'Punto de verificación inválido.' using errcode = 'P0001';
  end if;
  insert into verificacion_grupo (grupo_id, punto, marcado, registrado_por, registrado_por_nombre)
  values (p_grupo, p_punto, coalesce(p_marcado, false), p.id, p.nombre);
  perform anotar(p, null, p_grupo,
    case when p_marcado then 'Marcó el punto ' else 'Desmarcó el punto ' end || p_punto || ' de la verificación del grupo');
end $$;

create or replace function registrar_riesgo(p_grupo uuid, p_nivel nivel_riesgo, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare p perfiles; n text := trim(coalesce(p_nota, ''));
begin
  p := exigir_rol('impuestos','admin');
  if not exists (select 1 from grupos where id = p_grupo) then
    raise exception 'El grupo no existe.' using errcode = 'P0002';
  end if;
  if p_nivel is null then raise exception 'Elige el nivel de riesgo.' using errcode = 'P0001'; end if;
  if length(n) < 3 then raise exception 'Escribe por qué elegiste ese nivel.' using errcode = 'P0001'; end if;
  insert into riesgo_grupo (grupo_id, nivel, nota, registrado_por, registrado_por_nombre)
  values (p_grupo, p_nivel, n, p.id, p.nombre);
  perform anotar(p, null, p_grupo,
    'Registró riesgo ' || case p_nivel when 'bajo' then 'bajo (procede)' when 'medio' then 'medio (cuestionable)' else 'alto (no procede)' end, n);
end $$;

create or replace function registrar_factura_tipo(p_grupo uuid, p_folio text, p_tipo text) returns void
language plpgsql security definer set search_path = public as $$
declare p perfiles; f text := trim(coalesce(p_folio, ''));
begin
  p := exigir_rol('impuestos','admin');
  if not exists (select 1 from grupos where id = p_grupo) then
    raise exception 'El grupo no existe.' using errcode = 'P0002';
  end if;
  if f = '' then raise exception 'Escribe el folio.' using errcode = 'P0001'; end if;
  if p_tipo not in ('evento', 'personal') then
    raise exception 'Elige si la factura es del evento o de días personales.' using errcode = 'P0001';
  end if;
  insert into facturas_grupo (grupo_id, folio, tipo, registrado_por, registrado_por_nombre)
  values (p_grupo, f, p_tipo, p.id, p.nombre);
  perform anotar(p, null, p_grupo,
    'Registró folio de factura ' || case p_tipo when 'evento' then 'del evento' else 'de días personales' end || ': ' || f);
end $$;

create or replace function puede_subir_doc_credito(p_ruta text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from perfiles p
    where p.id = auth.uid() and p.activo and p.rol in ('credito','admin')
      and split_part(p_ruta, '/', 1) = 'cred'
      and exists (select 1 from grupos g where g.id::text = split_part(p_ruta, '/', 2))
  )
$$;

create or replace function registrar_doc_credito(
  p_grupo uuid, p_tipo text, p_descripcion text, p_ruta text, p_nombre text, p_mime text, p_bytes integer
) returns uuid
language plpgsql security definer set search_path = public as $$
declare p perfiles; d_id uuid; descr text := nullif(trim(coalesce(p_descripcion, '')), '');
begin
  p := exigir_rol('credito','admin');
  if not exists (select 1 from grupos where id = p_grupo) then
    raise exception 'El grupo no existe.' using errcode = 'P0002';
  end if;
  if p_tipo not in ('autorizacion', 'conciliacion', 'reporte_opera', 'extraordinario') then
    raise exception 'Tipo de documento inválido.' using errcode = 'P0001';
  end if;
  if p_tipo = 'extraordinario' and length(coalesce(descr, '')) < 3 then
    raise exception 'Describe qué es el documento extraordinario.' using errcode = 'P0001';
  end if;
  if split_part(p_ruta, '/', 1) <> 'cred' or split_part(p_ruta, '/', 2) <> p_grupo::text then
    raise exception 'Ruta de documento inválida.' using errcode = 'P0001';
  end if;
  insert into documentos_credito (grupo_id, tipo, descripcion, ruta, nombre_archivo, mime, bytes, subido_por, subido_por_nombre)
  values (p_grupo, p_tipo, left(descr, 500), p_ruta, left(trim(p_nombre), 200), p_mime, p_bytes, p.id, p.nombre)
  returning id into d_id;
  perform anotar(p, null, p_grupo, 'Subió ' || etiqueta_doc_credito(p_tipo) || ': ' || left(trim(p_nombre), 200), descr);
  return d_id;
end $$;

create or replace function registrar_folio_maestra(p_grupo uuid, p_folio text, p_nota text) returns void
language plpgsql security definer set search_path = public as $$
declare p perfiles; f text := trim(coalesce(p_folio, '')); n text := nullif(trim(coalesce(p_nota, '')), '');
begin
  p := exigir_rol('credito','admin');
  if not exists (select 1 from grupos where id = p_grupo) then
    raise exception 'El grupo no existe.' using errcode = 'P0002';
  end if;
  if f = '' then raise exception 'Escribe el folio de Opera.' using errcode = 'P0001'; end if;
  insert into folios_maestra_grupo (grupo_id, folio, nota, registrado_por, registrado_por_nombre)
  values (p_grupo, upper(f), left(n, 500), p.id, p.nombre);
  perform anotar(p, null, p_grupo, 'Registró folio de Opera de la cuenta maestra con la devolución: ' || upper(f), n);
end $$;
