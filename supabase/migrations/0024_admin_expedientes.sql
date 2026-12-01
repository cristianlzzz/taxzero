-- Administración puede hacer el paso de cualquier área sobre un expediente:
-- aprobar, pedir recaptura o marcar No aplica (Grupos), validar o devolver (Crédito),
-- cerrar, devolver o reabrir por auditoría (Impuestos).
-- Solo cambia quién tiene permiso; los estados, motivos y la bitácora siguen igual.
-- En la bitácora queda el nombre de quien lo hizo con el área "admin".

create or replace function revisar_expediente(
  p_expediente uuid, p_accion text, p_estado estado_exp,
  p_motivo text default null, p_docs tipo_doc[] default null
) returns estado_exp
language plpgsql security definer set search_path = public as $$
declare
  p perfiles;
  e expedientes;
  nuevo estado_exp;
  texto text;
  motivo text := nullif(trim(coalesce(p_motivo, '')), '');
  desde estado_exp[];
  roles rol_area[];
  requiere_motivo boolean := false;
begin
  case p_accion
    when 'aprobar' then roles := '{grupos,admin}'; desde := '{rev_grupos,dev_grupos}'; nuevo := 'val_credito'; texto := 'Aprobado y enviado a Crédito';
    when 'recaptura' then roles := '{grupos,admin}'; desde := '{rev_grupos,dev_grupos}'; nuevo := 'incompleta'; requiere_motivo := true;
    when 'no_aplica' then roles := '{grupos,admin}'; desde := '{pendiente,incompleta,rev_grupos,dev_grupos}'; nuevo := 'no_aplica'; texto := 'Marcado como No aplica'; requiere_motivo := true;
    when 'validar' then roles := '{credito,admin}'; desde := '{val_credito,dev_credito}'; nuevo := 'rev_impuestos'; texto := 'Validado y enviado a Impuestos';
    when 'devolver_grupos' then roles := '{credito,admin}'; desde := '{val_credito,dev_credito}'; nuevo := 'dev_grupos'; texto := 'Devuelto a Grupos'; requiere_motivo := true;
    when 'cerrar' then roles := '{impuestos,admin}'; desde := '{rev_impuestos}'; nuevo := 'cerrado'; texto := 'Expediente cerrado';
    when 'devolver_credito' then roles := '{impuestos,admin}'; desde := '{rev_impuestos}'; nuevo := 'dev_credito'; texto := 'Devuelto a Crédito'; requiere_motivo := true;
    when 'reabrir' then roles := '{impuestos,admin}'; desde := '{cerrado}'; nuevo := 'rev_impuestos'; texto := 'Reabierto por auditoría'; requiere_motivo := true;
    else raise exception 'Acción no válida.' using errcode = 'P0001';
  end case;

  p := exigir_rol(variadic roles);
  select * into e from expedientes where id = p_expediente for update;
  if e.id is null then raise exception 'El expediente no existe.' using errcode = 'P0002'; end if;
  if e.estado is distinct from p_estado then
    raise exception 'Otra persona ya cambió este expediente. Se actualizó la pantalla para que veas cómo quedó.' using errcode = 'P0001';
  end if;
  if not (e.estado = any (desde)) then
    raise exception 'Esta acción no aplica en el estado actual del expediente.' using errcode = 'P0001';
  end if;
  if requiere_motivo and (motivo is null or length(motivo) < 3) then
    raise exception 'Escribe el motivo.' using errcode = 'P0001';
  end if;
  if length(motivo) > 500 then
    raise exception 'El motivo es demasiado largo.' using errcode = 'P0001';
  end if;
  if p_accion = 'aprobar' and e.pasaporte_vence is null then
    raise exception 'Registra la fecha de vencimiento del pasaporte antes de aprobar.' using errcode = 'P0001';
  end if;

  if p_accion = 'recaptura' then
    if p_docs is null or cardinality(p_docs) = 0 then
      raise exception 'Elige qué documentos hay que volver a capturar.' using errcode = 'P0001';
    end if;
    select array_agg(t order by array_position(enum_range(null::tipo_doc), t)) into p_docs
      from (select distinct unnest(p_docs) t) x;
    select 'Pidió recapturar: ' || string_agg(etiqueta_doc(t), ', ') into texto from unnest(p_docs) t;
    update expedientes set estado = nuevo, recapturar = p_docs, actualizado_en = now() where id = e.id;
  else
    update expedientes set estado = nuevo, actualizado_en = now() where id = e.id;
  end if;

  perform anotar(p, e.id, e.grupo_id, texto, motivo);
  return nuevo;
end $$;
