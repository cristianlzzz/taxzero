-- Se quitan las cuentas de estación de captura (área "iPad de captura"): desde la
-- migración 0025 cada persona captura con su propia cuenta (Front Desk y Administración).
-- No se borra nada: las cuentas de estación que existan se quedan como están (desactivadas)
-- con todo su historial, y la bitácora sigue mostrando lo que capturaron.
-- A partir de ahora la base no permite crear, pasar al área iPad ni reactivar una cuenta de estación.

create or replace function sin_estaciones() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.rol = 'ipad' and new.activo then
    raise exception 'Las cuentas de estación de captura ya no se usan. Cada persona captura con su propia cuenta de Front Desk o Administración.'
      using errcode = 'P0001';
  end if;
  return new;
end $$;

drop trigger if exists perfiles_sin_estaciones on perfiles;
create trigger perfiles_sin_estaciones before insert or update on perfiles
  for each row execute function sin_estaciones();
