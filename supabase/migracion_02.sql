-- Stock Barrio · migración 02
-- Ejecutar DESPUÉS de schema.sql (en cada ambiente: desarrollo, certificación, producción).
--
-- Qué cambia:
--  1) Producto nuevo con existencia inicial -> se registra como una COMPRA con su fecha.
--  2) Editar el stock actual de un producto -> queda registrado como «Ajuste de stock» en el historial.
--  3) Varias líneas (productos) en una misma venta/compra, todo o nada.
--  4) El stock ya no se puede modificar directamente desde el cliente: solo mediante estas funciones.

-- ───────── Tipo «ajuste» con signo ─────────
alter table public.movimientos drop constraint if exists movimientos_tipo_check;
alter table public.movimientos
  add constraint movimientos_tipo_check check (tipo in ('compra', 'venta', 'ajuste'));
-- signo solo se usa en los ajustes (+1 sube el stock, -1 lo baja); compra/venta lo deducen del tipo.
alter table public.movimientos
  add column if not exists signo smallint not null default 1 check (signo in (1, -1));

-- ───────── El cliente ya no escribe en productos directamente ─────────
drop policy if exists productos_ins on public.productos;
drop policy if exists productos_upd on public.productos;
revoke insert, update on public.productos from authenticated;

-- ───────── Crear producto (con existencia inicial registrada como compra) ─────────
create or replace function public.crear_producto(
  p_nombre text, p_minimo integer, p_stock integer, p_fecha date default current_date)
returns public.productos
language plpgsql security definer set search_path = public
as $$
declare
  v_com uuid := public.mi_comercio();
  v_prod public.productos;
begin
  if v_com is null then raise exception 'La cuenta no tiene un comercio asociado'; end if;
  if p_nombre is null or length(trim(p_nombre)) = 0 then raise exception 'Ingresa un nombre'; end if;
  if p_minimo is null or p_minimo < 0 then raise exception 'El stock mínimo debe ser un entero igual o mayor que cero'; end if;
  if p_stock is null or p_stock < 0 then raise exception 'La existencia inicial debe ser un entero igual o mayor que cero'; end if;

  insert into public.productos (comercio_id, nombre, stock_minimo, stock_actual)
  values (v_com, trim(p_nombre), p_minimo, p_stock)
  returning * into v_prod;

  if p_stock > 0 then
    insert into public.movimientos (comercio_id, producto_id, tipo, cantidad, fecha, nota)
    values (v_com, v_prod.id, 'compra', p_stock, coalesce(p_fecha, current_date), 'Existencia inicial');
  end if;
  return v_prod;
end $$;

-- ───────── Editar producto (nombre, mínimo y stock actual) ─────────
-- Si el stock cambia, se deja un movimiento «ajuste» con la diferencia.
create or replace function public.editar_producto(
  p_id uuid, p_nombre text, p_minimo integer, p_stock integer, p_nota text default null)
returns public.productos
language plpgsql security definer set search_path = public
as $$
declare
  v_com uuid := public.mi_comercio();
  v_prod public.productos;
  v_delta integer;
begin
  if v_com is null then raise exception 'La cuenta no tiene un comercio asociado'; end if;
  if p_nombre is null or length(trim(p_nombre)) = 0 then raise exception 'Ingresa un nombre'; end if;
  if p_minimo is null or p_minimo < 0 then raise exception 'El stock mínimo debe ser un entero igual o mayor que cero'; end if;
  if p_stock is null or p_stock < 0 then raise exception 'El stock actual debe ser un entero igual o mayor que cero'; end if;

  select * into v_prod from public.productos where id = p_id and comercio_id = v_com for update;
  if not found then raise exception 'Producto no encontrado'; end if;

  v_delta := p_stock - v_prod.stock_actual;
  update public.productos
     set nombre = trim(p_nombre), stock_minimo = p_minimo, stock_actual = p_stock
   where id = v_prod.id
  returning * into v_prod;

  if v_delta <> 0 then
    insert into public.movimientos (comercio_id, producto_id, tipo, cantidad, signo, fecha, nota)
    values (v_com, v_prod.id, 'ajuste', abs(v_delta), case when v_delta > 0 then 1 else -1 end,
            current_date, coalesce(nullif(trim(p_nota), ''), 'Ajuste de stock'));
  end if;
  return v_prod;
end $$;

-- ───────── Varias líneas en una misma operación (todo o nada) ─────────
-- p_items: [{"producto_id": "<uuid>", "cantidad": 3}, ...]
create or replace function public.registrar_movimientos(
  p_tipo text, p_fecha date, p_nota text, p_items jsonb)
returns integer
language plpgsql security definer set search_path = public
as $$
declare
  v_item jsonb;
  v_n integer := 0;
begin
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Agrega al menos un producto';
  end if;
  if jsonb_array_length(p_items) > 50 then raise exception 'Máximo 50 productos por operación'; end if;

  for v_item in select * from jsonb_array_elements(p_items) loop
    perform public.registrar_movimiento(
      (v_item->>'producto_id')::uuid, p_tipo, (v_item->>'cantidad')::integer, p_fecha, p_nota);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ───────── Editar un movimiento (ahora también ajustes) ─────────
create or replace function public.editar_movimiento(
  p_id uuid, p_cantidad integer, p_fecha date, p_nota text default null)
returns public.movimientos
language plpgsql security definer set search_path = public
as $$
declare
  v_com uuid := public.mi_comercio();
  v_mov public.movimientos;
  v_prod public.productos;
  v_nuevo integer;
  v_signo integer;
begin
  if v_com is null then raise exception 'La cuenta no tiene un comercio asociado'; end if;
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'La cantidad debe ser un entero mayor que cero'; end if;

  select * into v_mov from public.movimientos where id = p_id and comercio_id = v_com for update;
  if not found then raise exception 'Movimiento no encontrado'; end if;
  select * into v_prod from public.productos where id = v_mov.producto_id for update;

  v_signo := case v_mov.tipo when 'compra' then 1 when 'venta' then -1 else v_mov.signo end;
  v_nuevo := v_prod.stock_actual + v_signo * (p_cantidad - v_mov.cantidad);
  if v_nuevo < 0 then raise exception 'La edición dejaría el stock en negativo (stock actual: %)', v_prod.stock_actual; end if;

  update public.productos set stock_actual = v_nuevo where id = v_prod.id;
  update public.movimientos
     set cantidad = p_cantidad, fecha = coalesce(p_fecha, fecha),
         nota = nullif(trim(p_nota), ''), editado_at = now()
   where id = v_mov.id
  returning * into v_mov;
  return v_mov;
end $$;

-- ───────── Permisos ─────────
revoke execute on function public.crear_producto(text, integer, integer, date) from public, anon;
revoke execute on function public.editar_producto(uuid, text, integer, integer, text) from public, anon;
revoke execute on function public.registrar_movimientos(text, date, text, jsonb) from public, anon;
grant execute on function public.crear_producto(text, integer, integer, date) to authenticated;
grant execute on function public.editar_producto(uuid, text, integer, integer, text) to authenticated;
grant execute on function public.registrar_movimientos(text, date, text, jsonb) to authenticated;
