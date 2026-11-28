// Pruebas de seguridad de Stock Barrio (integración contra el Supabase del ambiente configurado).
//
// Ejecutar:  npm.cmd test
//
// Variables (se leen de .env y .env.test, ambos fuera de Git):
//   .env       → VITE_SUPABASE_URL, VITE_SUPABASE_PUBLISHABLE_KEY
//   .env.test  → TEST_A_EMAIL, TEST_A_PASSWORD, TEST_B_EMAIL, TEST_B_PASSWORD
//                (dos cuentas DE PRUEBA, cada una con su propio comercio; ver .env.test.example)
//
// Sin las cuentas de prueba, las pruebas que las necesitan se marcan como «omitidas»
// (no cuentan como aprobadas). Sin URL/clave, se omite todo lo que usa Supabase.
//
// Ojo: estas pruebas dejan datos de prueba (productos «[TEST-SEG] …» y filas en intentos_login).
// No se pueden borrar con la clave pública; limpiar con el SQL del README de pruebas si se desea.

import { describe, it, before } from 'node:test'
import assert from 'node:assert/strict'
import { createClient } from '@supabase/supabase-js'
import { esc } from '../src/ui.js'

const URL = process.env.VITE_SUPABASE_URL
const KEY = process.env.VITE_SUPABASE_PUBLISHABLE_KEY || process.env.VITE_SUPABASE_ANON_KEY
const { TEST_A_EMAIL, TEST_A_PASSWORD, TEST_B_EMAIL, TEST_B_PASSWORD } = process.env

const hayConfig = Boolean(URL && KEY)
const hayCuentas = hayConfig && Boolean(TEST_A_EMAIL && TEST_A_PASSWORD && TEST_B_EMAIL && TEST_B_PASSWORD)
const SIN_CONFIG = 'Falta VITE_SUPABASE_URL / clave en .env'
const SIN_CUENTAS = 'Faltan las cuentas de prueba en .env.test (ver .env.test.example)'
const omitirConfig = hayConfig ? false : SIN_CONFIG
const omitirCuentas = hayCuentas ? false : (hayConfig ? SIN_CUENTAS : SIN_CONFIG)

const cliente = () => createClient(URL, KEY, { auth: { persistSession: false, autoRefreshToken: false } })
const hoy = () => new Date().toLocaleDateString('en-CA')
const INVALIDO = /invalid login/i

async function conSesion(email, password) {
  const c = cliente()
  const { error } = await c.auth.signInWithPassword({ email, password })
  assert.equal(error, null, `No se pudo iniciar sesión con una cuenta de prueba: ${error?.message}`)
  return c
}

// ───────────────────────────────────────────────────────────────────────────
// S1 · Credenciales inválidas (caso P02)
// ───────────────────────────────────────────────────────────────────────────
describe('S1 · Credenciales inválidas', { skip: omitirConfig }, () => {
  it('rechaza correo/contraseña incorrectos, no crea sesión y no entrega datos', async () => {
    const c = cliente()
    const { data, error } = await c.auth.signInWithPassword({
      email: `no-existe-${Date.now()}@example.com`, password: 'contraseña-incorrecta-123',
    })
    assert.match(error?.message ?? '', INVALIDO)
    assert.equal(data?.session ?? null, null)
    assert.equal((await c.auth.getSession()).data.session, null)
    const { data: filas } = await c.from('productos').select('id').limit(5)
    assert.deepEqual(filas ?? [], [])
  })

  it('el mensaje no revela si el correo existe', { skip: omitirCuentas }, async () => {
    const malA = await cliente().auth.signInWithPassword({ email: TEST_A_EMAIL, password: 'contraseña-incorrecta-123' })
    const malX = await cliente().auth.signInWithPassword({ email: `no-existe-${Date.now()}@example.com`, password: 'contraseña-incorrecta-123' })
    assert.equal(malA.error?.message, malX.error?.message)
  })
})

// ───────────────────────────────────────────────────────────────────────────
// S2 · Sin sesión no hay acceso a datos ni a operaciones (caso P01)
// ───────────────────────────────────────────────────────────────────────────
describe('S2 · Acceso anónimo (sin iniciar sesión)', { skip: omitirConfig }, () => {
  for (const tabla of ['productos', 'movimientos', 'comercios', 'perfiles', 'intentos_login']) {
    it(`no puede leer la tabla ${tabla}`, async () => {
      const { data, error } = await cliente().from(tabla).select('*').limit(5)
      assert.ok(error || (data ?? []).length === 0, `¡Un anónimo pudo leer filas de ${tabla}!`)
    })
  }

  it('no puede crear productos ni registrar movimientos', async () => {
    const c = cliente()
    const a = await c.rpc('crear_producto', { p_nombre: '[TEST-SEG] anónimo', p_minimo: 1, p_stock: 1, p_fecha: hoy() })
    assert.ok(a.error, 'Un anónimo pudo crear un producto')
    const b = await c.rpc('registrar_movimientos', {
      p_tipo: 'venta', p_fecha: hoy(), p_nota: null, p_items: [{ producto_id: '00000000-0000-0000-0000-000000000000', cantidad: 1 }],
    })
    assert.ok(b.error, 'Un anónimo pudo registrar movimientos')
  })
})

// ───────────────────────────────────────────────────────────────────────────
// S3 y S4 · Con dos cuentas reales (comercio A y comercio B)
// ───────────────────────────────────────────────────────────────────────────
describe('Con dos cuentas de prueba', { skip: omitirCuentas }, () => {
  let A, B, prod, movA

  before(async () => {
    A = await conSesion(TEST_A_EMAIL, TEST_A_PASSWORD)
    B = await conSesion(TEST_B_EMAIL, TEST_B_PASSWORD)
    const { data, error } = await A.rpc('crear_producto', {
      p_nombre: `[TEST-SEG] Producto de A ${Date.now()}`, p_minimo: 2, p_stock: 5, p_fecha: hoy(),
    })
    assert.equal(error, null, `A no pudo crear su producto de prueba: ${error?.message}`)
    prod = data
    const { data: mov } = await A.from('movimientos').select('id').eq('producto_id', prod.id).limit(1)
    movA = mov?.[0]
  })

  describe('S3 · Aislamiento entre comercios (caso P03)', () => {
    it('las cuentas A y B pertenecen a comercios distintos', async () => {
      const a = (await A.from('comercios').select('id')).data ?? []
      const b = (await B.from('comercios').select('id')).data ?? []
      assert.equal(a.length, 1); assert.equal(b.length, 1)
      assert.notEqual(a[0].id, b[0].id, 'A y B usan el mismo comercio: la prueba de aislamiento no sirve')
    })

    it('A sí ve su producto (control para que la prueba no sea vacía)', async () => {
      const { data } = await A.from('productos').select('id').eq('id', prod.id)
      assert.equal(data?.length, 1)
    })

    it('B no ve el producto de A ni en el listado ni por id', async () => {
      const lista = (await B.from('productos').select('id')).data ?? []
      assert.ok(!lista.some((p) => p.id === prod.id), 'B ve un producto de A en su listado')
      const porId = (await B.from('productos').select('*').eq('id', prod.id)).data ?? []
      assert.equal(porId.length, 0)
    })

    it('B no ve los movimientos de A', async () => {
      const { data } = await B.from('movimientos').select('id').eq('producto_id', prod.id)
      assert.equal((data ?? []).length, 0)
    })

    it('B no puede editar el producto ni los movimientos de A, ni vender su stock', async () => {
      const e1 = await B.rpc('editar_producto', { p_id: prod.id, p_nombre: 'hackeado', p_minimo: 0, p_stock: 999, p_nota: null })
      assert.match(e1.error?.message ?? '', /no encontrado/i)
      const e2 = await B.rpc('editar_movimiento', { p_id: movA.id, p_cantidad: 999, p_fecha: hoy(), p_nota: null })
      assert.match(e2.error?.message ?? '', /no encontrado/i)
      const e3 = await B.rpc('registrar_movimiento', { p_producto: prod.id, p_tipo: 'venta', p_cantidad: 1, p_fecha: hoy(), p_nota: null })
      assert.match(e3.error?.message ?? '', /no encontrado/i)
      // y el producto de A quedó intacto
      const { data } = await A.from('productos').select('nombre, stock_actual').eq('id', prod.id).single()
      assert.equal(data.stock_actual, 5)
      assert.ok(!/hackeado/.test(data.nombre))
    })
  })

  describe('S4 · El cliente no puede alterar el stock ni el historial directamente', () => {
    it('rechaza UPDATE, INSERT y DELETE directos sobre productos y movimientos', async () => {
      const u = await A.from('productos').update({ stock_actual: 9999 }).eq('id', prod.id)
      assert.ok(u.error, 'Se permitió modificar el stock directamente')
      const i = await A.from('productos').insert({ nombre: '[TEST-SEG] directo', stock_minimo: 0, stock_actual: 50 })
      assert.ok(i.error, 'Se permitió insertar un producto directamente')
      const m = await A.from('movimientos').insert({ producto_id: prod.id, tipo: 'compra', cantidad: 100, comercio_id: prod.comercio_id })
      assert.ok(m.error, 'Se permitió insertar un movimiento directamente')
      const d = await A.from('productos').delete().eq('id', prod.id)
      assert.ok(d.error, 'Se permitió borrar un producto')
      const dm = await A.from('movimientos').delete().eq('id', movA.id)
      assert.ok(dm.error, 'Se permitió borrar un movimiento')

      const { data } = await A.from('productos').select('stock_actual').eq('id', prod.id).single()
      assert.equal(data.stock_actual, 5, 'El stock cambió aunque las escrituras debían fallar')
    })
  })
})

// ───────────────────────────────────────────────────────────────────────────
// S5 · Bloqueo tras 3 intentos fallidos (migración 04)
// ───────────────────────────────────────────────────────────────────────────
describe('S5 · Bloqueo tras 3 contraseñas incorrectas', { skip: omitirConfig }, () => {
  it('bloquea la cuenta al tercer fallo y mantiene el bloqueo', async () => {
    const c = cliente()
    const email = `test-bloqueo-${Date.now()}@example.com` // correo ficticio: no toca cuentas reales
    assert.equal((await c.rpc('login_estado', { p_email: email })).data, false, 'Debe partir sin bloqueo')

    // Mismo flujo que la pantalla de login: intento fallido -> se informa el fallo
    for (const esperado of [1, 2, 3]) {
      const { error } = await c.auth.signInWithPassword({ email, password: 'incorrecta-123' })
      assert.match(error?.message ?? '', INVALIDO)
      const r = await c.rpc('login_fallo', { p_email: email })
      assert.equal(r.error, null, `login_fallo falló (¿se ejecutó la migración 04?): ${r.error?.message}`)
      assert.equal(r.data, esperado)
      const bloqueada = (await c.rpc('login_estado', { p_email: email })).data
      assert.equal(bloqueada, esperado >= 3, `Tras ${esperado} fallos el bloqueo debía ser ${esperado >= 3}`)
    }
    assert.equal((await c.rpc('login_estado', { p_email: email })).data, true)
    // el contador no se puede reiniciar sin sesión
    assert.ok((await c.rpc('login_ok')).error, 'Un anónimo pudo reiniciar el contador')
    assert.equal((await c.rpc('login_estado', { p_email: email })).data, true)
  })
})

// ───────────────────────────────────────────────────────────────────────────
// S6 · Anti-XSS: el texto dinámico se escapa antes de pintarse (no usa Supabase)
// ───────────────────────────────────────────────────────────────────────────
describe('S6 · Escape de HTML (anti-XSS)', () => {
  it('neutraliza etiquetas, comillas y atributos', () => {
    const peligros = ['<img src=x onerror=alert(1)>', '<script>alert(1)</script>', '" onmouseover="alert(1)', "' onfocus='alert(1)", '<a href="javascript:alert(1)">x</a>']
    for (const p of peligros) {
      const s = esc(p)
      assert.ok(!/[<>"']/.test(s), `Quedaron caracteres peligrosos sin escapar en: ${s}`)
    }
    assert.equal(esc(null), '')
    assert.equal(esc(undefined), '')
  })
})
