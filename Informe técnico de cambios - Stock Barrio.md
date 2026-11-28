# Informe técnico — Stock Barrio MVP

**Fecha:** 28 de noviembre de 2026
**Para qué sirve:** preparar la defensa ante el profesor (preguntas de «Evaluación personal 1 y 2»: diseño de sistemas, desarrollo de software, gestión de proyectos y evaluación de riesgos).
**Estado real, dicho sin adornos:** la aplicación está **construida y compila**. Se probó a mano solo una parte (inicio de sesión y creación de la base). **Los casos P01–P20 del plan de pruebas NO se han ejecutado todavía** y **no hay despliegue en Vercel**. Nada de este informe afirma lo contrario.

---

## 1. Resumen

Stock Barrio es una aplicación web **responsiva** para que un comercio de barrio controle sus existencias: registra productos, compras, ventas y ajustes, ve alertas de reposición y un informe básico.

| Capa | Tecnología | Rol |
| --- | --- | --- |
| Frontend | JavaScript + Vite (sin framework) | Pantallas, validaciones, navegación por `#/ruta` |
| Backend | **Supabase** (Postgres + Auth + API) | Datos, login, reglas de negocio en funciones SQL |
| Despliegue previsto | Vercel (archivos estáticos) | Aún **no realizado** |
| Código | Git, rama `develop` (+ `certificacion` y `produccion` previstas) | Control de versiones |

No hay servidor propio (no usamos Express): el navegador habla directo con Supabase y **la seguridad la imponen las reglas de la base de datos**, no el frontend.

```
Navegador (Vite/JS)  ──HTTPS──►  Supabase API  ──►  Postgres
   pantallas + validación          Auth (login)       tablas + RLS + funciones SQL
```

---

## 2. Requisitos cubiertos (según la matriz del plan de pruebas)

> El mapeo UC↔pantalla es el que se deduce de la matriz P01–P20. Debe contrastarse con el archivo «Casos de uso y alcance MVP», que no se revisó para este informe.

| UC (según el plan) | Qué hace la app | Dónde |
| --- | --- | --- |
| UC01 Ingreso | Login con correo y contraseña; cada cuenta ve solo su comercio | Pantalla de login, RLS |
| UC02 Consulta | Resumen (totales, movimientos recientes), búsqueda de productos | Resumen, Productos |
| UC03 Productos | Crear y editar (nombre, mínimo, stock actual) | Productos |
| UC04 Compra | Registrar compras (uno o varios productos) | Movimientos → Compra |
| UC05 Venta | Registrar ventas; rechaza si supera el stock | Movimientos → Venta |
| UC06 Ajuste | Al editar el stock actual queda un «Ajuste de stock» automático | Editar producto, Historial |
| UC07 Alertas | Productos bajo el mínimo | Alertas e informes |
| UC08 Informe | Compras, ventas y ajustes por período | Alertas e informes |
| UC09 Integridad | Movimiento y stock se guardan juntos o no se guarda nada | Funciones SQL |
| UC10 Mínimos | Cada producto tiene mínimo; la alerta se reevalúa | Productos, Alertas |

**Requisitos no funcionales aplicados:** responsivo (escritorio y móvil), seguridad por comercio, trazabilidad (todo cambio de stock deja un movimiento), validación de entradas en pantalla **y** en la base.

---

## 3. Frontend

**Pantallas** (basadas en el mockup de Figma, con los cambios pedidos):

| Ruta | Pantalla |
| --- | --- |
| (sin sesión) | Login |
| `#/resumen` | Resumen |
| `#/productos`, `#/productos/nuevo`, `#/productos/:id` | Lista, añadir y editar producto |
| `#/movimientos/venta`, `#/movimientos/compra` | Registrar venta / compra |
| `#/historial`, `#/historial/:id`, `#/historial/:id/editar` | Historial, ver y editar movimiento |
| `#/alertas` | Alertas e informes |

**Cambios sobre el mockup original**
- En Movimientos, «Ajuste» se reemplazó por la pestaña **Historial** (Venta | Compra | Historial).
- **Historial** nuevo: columnas Movimiento, Fecha, Acciones (**Ver** / **Editar**), con detalle y edición.
- **Añadir producto**: campo «Fecha de ingreso»; la existencia inicial se registra como una **compra** con esa fecha.
- **Editar producto**: ahora permite cambiar el **stock actual** (genera un ajuste en el historial) y un motivo opcional.
- **Movimientos**: «Seleccione un producto» y placeholder «Ingrese la cantidad del producto»; botón **Otro producto +** que arma un detalle (Editar / Eliminar por línea, y Cancelar | Agregar | Guardar al editar); botón **Cancelar venta/compra** con confirmación; más espacio sobre los botones.
- **Correo de la sesión** visible junto a «Cerrar sesión».
- **Bloqueo de cuenta** tras 3 contraseñas incorrectas, con mensaje «Comuníquese con soporte para recuperar la contraseña».

**Responsivo:** menú lateral en escritorio; barra inferior de 4 pestañas en móvil; filas de tabla convertidas en tarjetas; botones de 44 px de alto como mínimo.

**Calidad en el cliente:** todo texto que viene de la base se escapa antes de pintarse (`esc()`), lo que evita inyectar HTML/JavaScript desde un nombre de producto o una nota; las cantidades se validan como enteros positivos; la vista previa avisa si el stock quedaría negativo; los botones se deshabilitan mientras se guarda para evitar doble envío.

**Archivos:** `src/main.js` (router, login, layout), `src/views.js` (pantallas), `src/api.js` (llamadas a Supabase), `src/ui.js` (utilidades), `src/styles.css`, `src/supabase.js`.

---

## 4. Backend y base de datos

### 4.1 Tablas

| Tabla | Para qué | Columnas principales |
| --- | --- | --- |
| `comercios` | Un registro por tienda | `id`, `nombre` |
| `perfiles` | Une una cuenta de login con **un** comercio | `user_id` → `auth.users`, `comercio_id` |
| `productos` | Catálogo | `nombre`, `stock_minimo`, `stock_actual` (≥ 0), `activo`, `comercio_id` |
| `movimientos` | Historial de todo cambio de stock | `tipo` (`compra`/`venta`/`ajuste`), `cantidad` (> 0), `signo` (solo ajustes), `fecha`, `nota`, `created_at`, `editado_at`, `producto_id`, `comercio_id` |
| `intentos_login` | Contador de contraseñas incorrectas | `email`, `fallos`, `bloqueado` |

**Reglas de diseño:** los productos **no se borran**, se desactivan (`activo`) para conservar el historial; hay restricciones `CHECK` (stock no negativo, cantidad positiva, tipo válido); índices por comercio y fecha para las consultas del historial.

### 4.2 Funciones SQL (reglas de negocio, en el servidor)

| Función | Qué garantiza |
| --- | --- |
| `registrar_movimiento` | Valida tipo y cantidad, **bloquea la fila del producto** (evita que dos ventas simultáneas dejen stock negativo), actualiza el stock e inserta el movimiento en **la misma transacción** |
| `registrar_movimientos` | Varias líneas en una operación: **todo o nada** |
| `editar_movimiento` | Corrige cantidad/fecha/nota; recalcula el stock con la **diferencia**; rechaza si deja stock negativo; marca `editado_at` |
| `crear_producto` | Crea el producto y, si hay existencia inicial, registra la compra |
| `editar_producto` | Cambia nombre/mínimo/stock; si el stock cambia, deja un ajuste con la diferencia |
| `mi_comercio` | Devuelve el comercio de la cuenta (y nada si está bloqueada); base de todas las políticas |
| `crear_comercio_para_usuario` (trigger) | Al crear una cuenta, crea su comercio y perfil automáticamente |
| `login_estado` / `login_fallo` / `login_ok` | Bloqueo tras 3 intentos fallidos |

### 4.3 Migraciones (se ejecutan en orden en cada ambiente)

1. `schema.sql` — tablas, RLS, permisos, funciones base.
2. `migracion_02.sql` — ajuste automático, creación/edición de producto atómica, varias líneas por operación; el cliente deja de escribir en `productos`.
3. `migracion_03.sql` — comercio y perfil automáticos al crear una cuenta (y arreglo de cuentas previas).
4. `migracion_04.sql` — bloqueo tras 3 intentos fallidos.

---

## 5. Seguridad (controles aplicados)

| Control | Qué hace | Dónde |
| --- | --- | --- |
| **RLS (seguridad por fila)** | Cada cuenta solo lee los datos de su comercio; se evita que el Comercio A vea al B (caso P03) | `schema.sql` |
| **Permisos mínimos** | El cliente solo puede **leer**; no puede escribir directo en `productos` ni `movimientos`. Todo cambio pasa por funciones | `schema.sql`, `migracion_02.sql` |
| **Funciones `security definer` con `search_path` fijo** | Evita que se suplanten objetos del sistema | todas las funciones |
| **Integridad transaccional** | Movimiento y stock nunca quedan desfasados (P12) | funciones SQL |
| **Validación doble** | Pantalla y base validan cantidades, tipos y nombres | `views.js`, SQL |
| **Anti-XSS** | Escape de todo texto dinámico | `ui.js` → `esc()` |
| **Secretos fuera del código** | La URL y la clave pública van en `.env`, excluido por `.gitignore` (igual que `node_modules`, `dist`, `.node`) | `.gitignore` |
| **Clave correcta en el cliente** | Solo se usa la clave *publishable*; la `secret`/`service_role` **nunca** va en la app | `.env` |
| **Bloqueo por intentos** | A los 3 fallos la cuenta queda bloqueada y **no puede leer ni escribir datos** aunque conozca la contraseña | `migracion_04.sql` |
| **Mensajes que no filtran datos** | El login no revela si el correo existe | `main.js` |

---

## 6. Riesgos y vulnerabilidades identificados

> Lista elaborada para este informe a partir de lo construido. **No** es una evaluación formal ni sigue una norma específica; las políticas de seguridad de la organización deben contrastarse aparte.

| # | Riesgo | Control actual | Estado / qué falta |
| --- | --- | --- | --- |
| R1 | Un comercio ve datos de otro | RLS + `mi_comercio()` | Controlado; **falta probarlo** (P03) |
| R2 | Stock inconsistente por fallos o ventas simultáneas | Transacciones + bloqueo de fila | Controlado; **falta probarlo** (P12) |
| R3 | Registro libre: cualquiera crea una cuenta y obtiene comercio | Se recomendó desactivar «Allow new users to sign up» | **Pendiente de confirmar** en Supabase |
| R4 | Bloquear a un tercero a propósito (3 fallos falsos con su correo) | Ninguno completo | **Limitación conocida**: validación real requiere *Auth Hook* del lado servidor (depende del plan) |
| R5 | Adivinar contraseñas | Límite por IP de Supabase + bloqueo de datos | Parcial: no se frena el intento, se impide usar los datos |
| R6 | Pérdida de datos | Ninguno | **Riesgo abierto**: el proyecto gratuito mostró «Sin copias de seguridad» |
| R7 | Ambientes mezclados (hoy hay un solo proyecto Supabase etiquetado «producción») | — | **Pendiente**: crear proyectos separados para certificación y producción |
| R8 | Filtración de claves | `.env` ignorado; solo clave pública en el cliente | Controlado; si se sube por error, **rotar** |
| R9 | Inyección de HTML | `esc()` | Controlado |
| R10 | Sin trazabilidad de **quién** hizo un cambio | Solo `created_at` y `editado_at` | Mejora futura (auditoría) |
| R11 | Cantidades solo enteras (no sirve para 0,5 kg) | — | Limitación del MVP |
| R12 | Historial limitado a los 100 movimientos más recientes | — | Limitación del MVP |

---

## 7. Cambios realizados (resumen cronológico)

1. Proyecto base: Vite + Supabase, esquema inicial con RLS y funciones atómicas, 7 pantallas del mockup.
2. Ajustes de diseño pedidos: pestaña **Historial** y pantallas Ver/Editar movimiento.
3. Mejoras en Productos y Movimientos: fecha de ingreso, edición de stock, selector sin preselección, placeholder, varias líneas, cancelar, espaciados (migración 02).
4. Correo de sesión visible y botón «Otro producto +».
5. Comercio automático por cuenta (migración 03).
6. Bloqueo tras 3 intentos fallidos (migración 04).
7. Soporte de entorno: Node portable dentro del proyecto (sin instalar en Windows) y repositorio Git en rama `develop`.

---

## 8. Pruebas y puesta en producción: lo que hay y lo que falta

- **Hecho:** el proyecto **compila**; se probó a mano el login y la creación de la base.
- **Falta (honesto):** ejecutar P01–P20 en desarrollo, certificación y producción, con evidencias; desplegar en Vercel; crear los proyectos Supabase de certificación y producción; probar usabilidad con comerciantes.
- **Decisiones del plan aún abiertas:** regla de alerta con igualdad (la app usa `stock <= mínimo`), motivo del ajuste, producto con historial que deja de venderse (hoy se desactiva), definición de rotación.
- **Cambios que afectan el plan:** existencia inicial como compra (P04), ajuste automático (P10), operaciones de varias líneas (P11/P12) y bloqueo de cuenta (casos nuevos). **El plan de pruebas debe actualizarse.**

---

## 9. Preguntas probables y guía de respuesta

> Las preguntas de las imágenes «Evaluación personal 1 y 2» piden **elegir un nivel** (Sobresaliente, Sobre lo esperado, Esperado, No desarrollado). Esa autoevaluación es **tuya y del equipo**: elijan según las evidencias reales de la sección 8, no según lo que suena mejor. Abajo van los puntos que sí puedes respaldar.

**Diseño de sistemas de información** — *requerimientos funcionales y no funcionales, procesos de negocio, solución segura*
- Respaldo: casos de uso UC01–UC10 y alcance MVP; requisitos no funcionales (responsivo, seguridad por comercio, integridad); proceso de negocio compra → stock → alerta → informe; seguridad desde el diseño (RLS, funciones, bloqueo).
- Cuidado: el levantamiento con el cliente real (entrevistas) debe estar en sus documentos; este informe no lo demuestra.

**Desarrollo de software** — *diseño lógico y físico de la base, integración de componentes y servicios, pruebas, instalación en producción*
- Respaldo: modelo de 5 tablas con restricciones e índices (diseño lógico/físico), integración frontend ↔ Supabase (API y Auth), reglas en funciones SQL, migraciones versionadas.
- Cuidado: **pruebas y producción aún no están hechas**. Digan eso claramente y muestren el plan y la matriz P01–P20; no los presenten como ejecutados.

**Gestión de proyectos informáticos** — *arquitectura, diseño, requisitos, calidad y estándares*
- Respaldo: arquitectura de 3 piezas, ramas por ambiente (`develop`, `certificacion`, `produccion`), migraciones en orden, plan de pruebas con criterios de aprobación (95 % y 100 % de críticos), registro de decisiones pendientes.
- Cuidado: no citen normas o estándares específicos que no hayan aplicado de verdad.

**Evaluación de riesgos y vulnerabilidades** — *identificar, evaluar y documentar riesgos y controles según las políticas de seguridad de la organización*
- Respaldo: sección 6 de este informe (12 riesgos con control y estado) y la sección 5 (controles aplicados).
- Cuidado: reconozcan las limitaciones R3, R4, R6 y R7; mostrar que las conocen es mejor que ocultarlas. Esta tabla fue elaborada sin una metodología formal ni contraste con las políticas de la organización.

**Habilidades personales, sociales y empleabilidad** — pregunta 6: es una reflexión **propia** (trabajo en equipo, comunicación, aprendizaje, decisiones de futuro laboral). No corresponde redactarla por ustedes. Preparen ejemplos concretos del proyecto: qué decisiones tomaron como equipo, qué problema resolvieron y qué aprendieron.

**Demostración sugerida (5 min):** login → crear producto con fecha → ver la compra en el historial → venta de dos productos con «Otro producto +» → alerta bajo mínimo → intentar vender de más (rechazo) → mostrar el bloqueo tras 3 intentos con una cuenta de prueba → vista móvil.
