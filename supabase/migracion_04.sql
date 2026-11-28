-- Stock Barrio · migración 04: bloqueo de cuenta tras 3 intentos fallidos de contraseña
-- Ejecutar DESPUÉS de migracion_03.sql.
--
-- Cómo funciona:
--  · La pantalla de login informa cada contraseña incorrecta (login_fallo) y consulta
--    si la cuenta está bloqueada antes de intentar (login_estado).
--  · Con 3 fallos seguidos la cuenta queda bloqueada.
--  · Una cuenta bloqueada NO puede leer ni escribir datos, aunque conozca la contraseña:
--    mi_comercio() devuelve null y todas las políticas y funciones dejan de aceptarla.
--  · Un inicio de sesión correcto reinicia el contador (login_ok).
--
-- Para desbloquear una cuenta (soporte), ejecutar en el SQL Editor:
--   update public.intentos_login set fallos = 0, bloqueado = false
--   where email = 'correo@del-usuario.cl';
-- Y para restablecer su contraseña: Authentication → Users → (usuario) → Send password recovery.

create table if not exists public.intentos_login (
  email text primary key check (length(email) <= 254),
  fallos integer not null default 0,
  bloqueado boolean not null default false,
  ultimo_fallo timestamptz
);
alter table public.intentos_login enable row level security;
revoke all on public.intentos_login from anon, authenticated;  -- solo accesible vía las funciones de abajo

-- ¿Está bloqueada esta cuenta?
create or replace function public.login_estado(p_email text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select coalesce((select bloqueado from public.intentos_login
                    where email = lower(trim(coalesce(p_email, '')))), false)
$$;

-- Registra una contraseña incorrecta; devuelve el total de fallos. Con 3 se bloquea.
create or replace function public.login_fallo(p_email text)
returns integer
language plpgsql security definer set search_path = public
as $$
declare
  v_email text := lower(trim(coalesce(p_email, '')));
  v_fallos integer;
begin
  if v_email = '' or length(v_email) > 254 then return 0; end if;

  insert into public.intentos_login as i (email, fallos, ultimo_fallo)
  values (v_email, 1, now())
  on conflict (email) do update
     set fallos = case when i.bloqueado then i.fallos else i.fallos + 1 end,
         ultimo_fallo = now()
  returning fallos into v_fallos;

  update public.intentos_login set bloqueado = true
   where email = v_email and fallos >= 3 and not bloqueado;
  return v_fallos;
end $$;

-- Inicio de sesión correcto: reinicia el contador de la cuenta que acaba de entrar.
create or replace function public.login_ok()
returns void
language sql security definer set search_path = public
as $$
  update public.intentos_login set fallos = 0
   where email = lower(coalesce(auth.jwt()->>'email', '')) and not bloqueado
$$;

-- Una cuenta bloqueada no tiene comercio efectivo: no ve ni modifica nada.
create or replace function public.mi_comercio()
returns uuid
language sql stable security definer set search_path = public
as $$
  select p.comercio_id
    from public.perfiles p
   where p.user_id = auth.uid()
     and not exists (select 1 from public.intentos_login i
                      where i.bloqueado and i.email = lower(coalesce(auth.jwt()->>'email', '')))
$$;

revoke execute on function public.login_estado(text) from public;
revoke execute on function public.login_fallo(text) from public;
revoke execute on function public.login_ok() from public, anon;
grant execute on function public.login_estado(text) to anon, authenticated;
grant execute on function public.login_fallo(text) to anon, authenticated;
grant execute on function public.login_ok() to authenticated;
