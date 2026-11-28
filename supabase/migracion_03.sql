-- Stock Barrio · migración 03
-- Ejecutar DESPUÉS de migracion_02.sql.
--
-- Al crear una cuenta (Authentication → Users → Add user), se crea automáticamente
-- su comercio y su perfil. Ya no hay que asociar nada a mano.
-- Opcional: si al crear el usuario se define el metadato "comercio", se usa como nombre.

create or replace function public.crear_comercio_para_usuario()
returns trigger
language plpgsql security definer set search_path = public
as $$
declare
  v_comercio uuid;
begin
  insert into public.comercios (nombre)
  values (coalesce(nullif(trim(new.raw_user_meta_data->>'comercio'), ''), 'Comercio de ' || coalesce(new.email, 'cuenta nueva')))
  returning id into v_comercio;

  insert into public.perfiles (user_id, comercio_id) values (new.id, v_comercio);
  return new;
end $$;

drop trigger if exists al_crear_usuario on auth.users;
create trigger al_crear_usuario
  after insert on auth.users
  for each row execute function public.crear_comercio_para_usuario();

-- Cuentas que ya existían sin comercio (por ejemplo, creadas antes de esta migración)
do $$
declare
  u record;
  v_comercio uuid;
begin
  for u in select id, email from auth.users where id not in (select user_id from public.perfiles) loop
    insert into public.comercios (nombre) values ('Comercio de ' || coalesce(u.email, 'cuenta'))
    returning id into v_comercio;
    insert into public.perfiles (user_id, comercio_id) values (u.id, v_comercio);
  end loop;
end $$;
