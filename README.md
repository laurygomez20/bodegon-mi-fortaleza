# Bodegón Mi Fortaleza

Aplicación de gestión para un comercio, hecha con **SvelteKit + Supabase**: inventario, ventas, cortes de caja, reportes y administración de usuarios.

## Puesta en marcha

1. Instalá las dependencias:

   ```sh
   npm install
   ```

2. Copiá `.env.example` como `.env` y completá las credenciales de Supabase:

   ```sh
   PUBLIC_SUPABASE_URL=https://tuproyecto.supabase.co
   PUBLIC_SUPABASE_ANON_KEY=tu-clave-publica
   SUPABASE_SERVICE_ROLE_KEY=tu-clave-service-role
   ```

   - `PUBLIC_SUPABASE_URL` y `PUBLIC_SUPABASE_ANON_KEY`: Settings → API. Son públicas por diseño.
   - `SUPABASE_SERVICE_ROLE_KEY`: Settings → API → `service_role`. Es un **secreto de servidor**: solo se usa en `src/lib/server/` y **nunca** llega al navegador. Es opcional: solo se usa al crear cuentas desde la app para que queden confirmadas sin enviar emails. **No** hace falta para eliminar cuentas.

   Las variables se declaran y validan en `src/env.ts` (API `defineEnvVars` de SvelteKit 3); las públicas se consumen desde `$app/env/public` y la secreta desde `$app/env/private`.

3. **Ejecutá `supabase/correcciones.sql`** en Supabase → SQL Editor → New query → pegar todo → Run. Es idempotente. El script:

   - Normaliza nombres con espacios extra y valida precio/stock no negativos.
   - Activa RLS en `productos` y crea los permisos de administrador.
   - Crea la tabla `perfiles` (rol `caja` o `administrador` por usuario) y el trigger que copia el rol elegido al registrarse.
   - Crea las tablas `ventas` y `venta_items`.
   - Crea las funciones `registrar_venta` (venta atómica con control de stock y presentaciones) y `resumen_ventas` (cortes y reportes).
   - Crea la función `eliminar_usuario` (borra cuentas, solo administradores, sin necesitar la service key).
   - Crea el cierre de caja: tabla `cierres_caja`, columna `ventas.cierre_id` y función `cerrar_caja`.
   - Crea los cierres automáticos: tabla `cierres_periodo` y las funciones que generan el cierre semanal y mensual.
   - Crea las salidas de caja y la función `registrar_consumo_interno`, que descuenta varios productos en un mismo consumo interno.
   - Agrega el **stock mínimo por producto** y las alertas de stock bajo.
   - Crea la sección de **cambio de moneda**: tablas `tasas_cambio` y `conversiones_moneda`, y las funciones `guardar_tasa_cambio` y `registrar_conversion`.
   - Intenta activar `pg_cron` y programa los cierres automáticos (si no puede, explica cómo activarlo a mano).
   - Intenta habilitar el registro y desactivar la confirmación por email.

   > ⚠️ **Sin este script**, el inventario funciona (con RLS desactivada), pero **Ventas, Reportes y Usuarios no pueden funcionar** porque faltan las tablas y funciones. La app muestra un aviso claro en esas páginas.

   Si además querés facturar en bolívares, ejecutá en el SQL Editor los scripts `supabase/datos-cliente.sql`, `supabase/medios-pago.sql` y `supabase/tasa-ventas.sql` (en ese orden). `tasa-ventas.sql` agrega la tasa de ventas, guarda el equivalente en bolívares de cada factura y se puede correr más de una vez.

   Para usar **ventas a crédito (fiados)**, ejecutá además `supabase/creditos-fiados.sql` (después de los anteriores). Es idempotente: crea clientes, fiados, abonos, límites de crédito y actualiza las funciones de cierre para contar los abonos como ingreso. Hasta que no se corra, Ventas y Cierre de caja siguen funcionando como siempre y el panel **Cuentas por cobrar** muestra un aviso.

4. Levantá el servidor:

   ```sh
   npm run dev
   ```

## Base de datos

Tabla `productos`: `id` (uuid), `codigo_barra`, `nombre`, `precio` (por unidad), `stock` (siempre en unidades), `stock_minimo` (nivel de alerta), `unidades_por_bulto`, `unidades_por_caja` y `created_at`.

Tablas de ventas:

- `ventas`: `id`, `fecha`, `usuario_id`, `usuario_email`, `medio_pago` (`efectivo`, `tarjeta`, `transferencia`, `movil`, `nequi` o `bancolombia`), `total` (COP), `cliente_nombre`, `cliente_cedula`, `almacen_id` y, si aplica, `tasa_venta` y `total_ves` (Bs).
- `venta_items`: `id`, `venta_id`, `producto_id`, `nombre`, `cantidad`, `precio_unitario`, `presentacion` (`unidad`, `bulto`, `caja` o `bandeja`), `unidades` (cuántas unidades descuenta cada presentación) y `precio_mayor_id` (si se vendió con un precio al mayor). Guarda una **copia** del nombre, el precio y el factor al momento de la venta, así el historial no cambia si después se edita o elimina el producto.
- `precios_mayor`: precios especiales por **bulto**, **caja** o **bandeja** de cada producto (`producto_id`, `presentacion`, `unidades`, `precio`). Solo el administrador los carga y los elimina; la caja los usa al vender.

Tablas de créditos (`supabase/creditos-fiados.sql`):

- `clientes`: `id`, `nombre`, `cedula`, `limite_credito` (NULL = sin límite), `activo` y fechas de alta/edición.
- `fiados`: `id` (se muestra como `F-…`), `fecha`, `cliente_id`, quién registró, `almacen_id`, `total`, `saldo` y `nota`.
- `fiado_items`: copia del detalle de cada fiado (igual que `venta_items`).
- `abonos_cliente`: `id`, `fecha`, `cliente_id`, `monto`, `medio_pago`, `nota` y `cierre_id` (NULL hasta el cierre).
- `abono_aplicaciones`: cómo se repartió cada abono entre los fiados pendientes.

La tabla `perfiles` guarda el rol oficial de cada cuenta (`id`, `email`, `rol`, `creado_en`).

Tablas de multialmacén:

- `almacenes`: la sede principal (`tipo = 'central'`) y los puestos ambulantes (`tipo = 'puesto'`, con el `dia` en que se usan).
- `existencias`: stock por producto y almacén (`almacen_id`, `producto_id`, `stock`). La fila del central se mantiene sincronizada con `productos.stock`.
- `transferencias` y `transferencia_items`: historial de salidas, devoluciones y traslados, con quién los hizo y el detalle de productos.
- `ventas.almacen_id`: indica desde qué almacén se vendió (central o puesto).

## Moneda

Todos los montos y precios se manejan en **pesos colombianos (COP)** y se muestran **sin centavos** (por ejemplo, `$ 2.500`). Los precios de los productos se cargan como números enteros de pesos y el servidor rechaza valores con decimales.

## Cambio de bolívares a pesos

La sección **Cambio de moneda** de la barra de navegación permite convertir bolívares (VES) a pesos (COP). El único dato que se ingresa es el **monto en bolívares**:

1. El **administrador** carga o reemplaza la **tasa del día** con el botón **Guardar tasa del día**. La tasa se guarda por fecha (hora de Venezuela) y admite decimales (por ejemplo, `38,5` COP por bolívar).
2. Al escribir un monto en bolívares, el sistema multiplica por la tasa vigente y muestra el resultado en pesos **automáticamente**, sin apretar ningún botón. No hay nota, comentario ni destino de inventario: solo el monto.
3. Al confirmar con **Registrar conversión**, la base vuelve a calcular el resultado con la tasa guardada (no confía en el navegador) y guarda el movimiento con fecha, usuario, monto en VES, tasa usada y monto en COP.

El administrador ve en la misma página el **historial completo del local**, con totales en bolívares y pesos y el estado de cada movimiento (pendiente de cierre o ya cerrado). El rol `caja` ve los últimos movimientos y puede registrar conversiones, pero no puede cambiar la tasa.

### Tasa de ventas (facturación en bolívares)

En la misma sección **Cambio de moneda** hay una segunda tasa, independiente de la de cambio:

1. El **administrador** carga o reemplaza la **tasa de ventas del día** con el botón **Guardar tasa de ventas** (también en COP por bolívar, con decimales).
2. En **Ventas**, al elegir **Tarjeta**, **Transferencia** o **Pago móvil**, el carrito muestra el equivalente en bolívares calculado como `total en pesos ÷ tasa de ventas`, antes de registrar. Los demás medios siguen mostrando solo pesos.
3. Al registrar, la base guarda en la venta la tasa usada y el total en bolívares (no confía en el navegador). El recibo imprime ambos totales y **Reportes** y **Cierre de caja** los listan en columnas separadas.

Si no hay tasa de ventas cargada para el día, la venta se registra igual y solo se muestra el total en pesos, con un aviso. Las ventas ya registradas conservan la tasa y el equivalente que tenían al momento de facturar.

### Cierre de caja

El equivalente en pesos de cada conversión se descuenta del efectivo al cerrar la caja: el local recibió bolívares en lugar de esos pesos, así que no deben contarse como dinero disponible.

- En **Cierre de caja** se listan las conversiones pendientes y su equivalente a descontar.
- El neto se calcula como `total de ventas + abonos de clientes - gastos en efectivo - conversiones`.
- El comprobante de cierre, el historial y los cierres semanales/mensuales muestran los abonos sumados y el cambio de moneda descontado, para que las cuentas cuadren y no falte plata.
- Al cerrar, las conversiones y los abonos quedan marcados con el número de cierre, igual que las ventas y salidas.

> ⚠️ Si la página avisa que falta ejecutar `supabase/correcciones.sql`, volvé a correr el script en Supabase → SQL Editor. Es idempotente: actualiza las tablas y funciones de cambio de moneda y de cierre. La conversión **no modifica el stock**.

## Ventas a crédito (fiados) y cuentas por cobrar

En **Ventas**, el medio de pago **Crédito / fiado** permite dejar el monto anotado a nombre de un cliente:

1. El cajero elige un **cliente existente** o ingresa el **nombre (y cédula opcional) de uno nuevo**; el cliente es **obligatorio**: el botón no se habilita hasta que haya uno. Si la cédula ya existe, se reutiliza ese cliente en lugar de duplicarlo.
2. Al registrar, la función `registrar_fiado` descuenta el stock **igual que una venta** (central o puesto, con el mismo bloqueo atómico) y guarda el detalle en `fiados`/`fiado_items`. **No escribe en `ventas`**, así que no suma a Reportes ni al total de ventas del cierre.
3. Se imprime una constancia de fiado con el saldo pendiente. El stock ya quedó descontado y el monto figura como deuda del cliente.

En **Cuentas por cobrar** (barra de navegación), caja y administrador ven quién debe y cuánto debe. Al **hacer clic en el nombre del cliente se abre una ventana flotante** con su deuda, la lista de productos que se llevó y los abonos que realizó, cada movimiento con **fecha y hora**, quién lo registró y su estado. El detalle también se puede abrir con un enlace `?cliente=<id>` y se cierra con la **✕**, el botón **Cerrar**, haciendo clic fuera o con **Escape**.

- El **administrador** puede crear clientes, poner un **límite de crédito por cliente** (vacío = sin límite) y activar/desactivar clientes. Si un fiado supera el límite, se rechaza y **no se descuenta el stock**.
- Caja y administrador pueden **registrar abonos** con medio de pago y nota. El abono se aplica a los fiados más viejos primero (FIFO), reduce la deuda y **se suma al cierre de caja** como ingreso. No se puede abonar a un cliente sin deuda ni por más de lo que debe.

Los clientes nuevos creados desde la caja arrancan **sin límite** hasta que el administrador les asigne uno.

## Stock por presentaciones

El stock se controla **siempre en unidades**, pero cada producto define cuántas unidades trae un **bulto** y una **caja**:

- `unidades_por_bulto`: unidades que descuenta vender un bulto (mínimo 1).
- `unidades_por_caja`: unidades que descuenta vender una caja (mínimo 1).

Por ejemplo, si un producto tiene `unidades_por_bulto = 12` y `unidades_por_caja = 24`, vender 2 bultos descuenta 24 unidades del stock.

El **precio** cargado es el de **una unidad**. El precio de un bulto o una caja se calcula multiplicando ese precio por el factor correspondiente. Al vender, el cajero elige la presentación y el sistema guarda en `venta_items` cuál se vendió, su factor y el precio de esa presentación, para que el historial y la factura no cambien si después se editan los factores.

## Precios al mayor

En la sección **Precios al mayor** de la barra de navegación, el administrador agrega precios especiales para vender más barato por cantidad. Cada precio se carga con:

- **Producto**: se elige de los productos que ya existen en el inventario (no es una lista aparte).
- **Presentación**: **bulto**, **caja** o **bandeja**.
- **Unidades que trae**: cuántas unidades contiene esa presentación (por ejemplo, 24).
- **Precio al mayor**: el total de esa presentación, que suele ser más barato que comprar las mismas unidades sueltas.

La tabla muestra el producto, la presentación, las unidades, el precio y el **precio por unidad** equivalente, para comparar contra el precio normal. El botón **Eliminar** borra el precio al mayor. Solo el rol `administrador` puede modificar los precios; las políticas RLS de `precios_mayor` lo garantizan también en la base. El rol `caja` puede entrar a la misma sección para consultar el catálogo, pero no ve el formulario ni el botón de eliminar.

En **Ventas**, los precios al mayor aparecen en una sección verde aparte, debajo del listado de productos, con el producto, la presentación, sus unidades y su precio. El botón **Agregar** los suma al carrito con ese precio y descuenta del stock las unidades de esa presentación. El servidor resuelve el precio y las unidades desde `precios_mayor` (no confía en el navegador) y guarda en la venta cuál precio al mayor se usó.

## Multialmacenes y transferencias

El sistema trabaja con tres almacenes creados por `supabase/correcciones.sql`:

| Almacén                                 | Tipo      | Uso                       |
| --------------------------------------- | --------- | ------------------------- |
| `Bodegón Mi Fortaleza (sede principal)` | `central` | Sede principal y depósito |
| `Puesto del sábado`                     | `puesto`  | Puesto ambulante          |
| `Puesto del domingo`                    | `puesto`  | Puesto ambulante          |

`productos.stock` es siempre el **stock de la sede principal**. El stock de cada puesto vive en la tabla `existencias`, que se controla y se mueve solo desde **Almacenes** (no se edita a mano).

### 1. Inventario principal

Se carga como siempre desde **Productos**: al crear un producto o reponer stock, las unidades entran a la sede principal. La página **Almacenes** muestra la matriz de stock por producto y por almacén, con los totales de cada sede y puesto.

### 2. Salidas a los puestos

En **Almacenes → Movimientos de stock**, el administrador elige **Salida a puesto**, selecciona el puesto y agrega productos con su presentación (unidad, bulto o caja). Al confirmar, la función SQL `transferir_stock`:

1. Verifica que la sede principal tenga stock suficiente.
2. Descuenta las unidades de `productos.stock` (sede principal).
3. Suma las mismas unidades a la fila del puesto en `existencias`.
4. Guarda el movimiento en `transferencias` y `transferencia_items`.

Todo ocurre en una sola transacción: si un producto no alcanza, no se mueve nada.

### 3. Devolución de sobrantes

El lunes (o cuando se cierre el puesto) se elige **Devolución de sobrantes**, el puesto de origen y los productos que volvieron. El movimiento hace el camino inverso: descuenta del puesto y suma a la sede principal, dejando el sobrante disponible otra vez en el inventario central. El historial de la misma página muestra cada salida y devolución con fecha, usuario, recorrido, unidades y detalle.

### Vender desde un puesto

En **Ventas**, el cajero elige el **almacén** con un selector arriba de la lista. El sistema muestra únicamente el stock de ese almacén y la función `registrar_venta` descuenta:

- de `productos.stock` si vende desde la sede principal;
- de `existencias` si vende desde un puesto.

La venta queda asociada a ese almacén (`ventas.almacen_id`) y el recibo impreso muestra desde dónde se vendió.

> Para habilitar todo esto hay que volver a ejecutar `supabase/correcciones.sql` en Supabase (es idempotente). Sin ese paso, las páginas de ventas avisan que faltan las tablas de almacenes.

## Roles y acceso

El sistema exige iniciar sesión antes de entrar a cualquier página (todo lo que no sea `/login` o `/registro` redirige al login).

| Rol             | Qué puede hacer                                                                                                                                                                          |
| --------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `caja`          | Facturar e imprimir, registrar ventas y fiados, registrar abonos, cerrar la caja, consultar productos, cuentas por cobrar y ver el historial de ventas.                                  |
| `administrador` | Inventario completo (alta, edición, borrado y stock), reportes/cortes, historial de cierres y salidas de caja, usuarios, clientes, límites de crédito y abonos. **No** vende ni factura. |

Los permisos se controlan en el **servidor** (guardia en `src/hooks.server.ts`, `load` de cada página y form actions) y también en la base con RLS, no solo en la interfaz.

### Crear cuentas

1. **Desde la app** (recomendado): en el login, «Crear cuenta» lleva a `/registro` (nombre, apellido, email, contraseña, confirmación y elección de rol). La cuenta queda activa de inmediato e ingresa automáticamente.
   - Si `SUPABASE_SERVICE_ROLE_KEY` está configurada, la cuenta se crea ya confirmada, sin enviar emails.
   - Sin la clave se usa el registro público de Supabase: para entrar al instante, **desactivá «Confirm email»** en Authentication → Sign In / Up.
2. **Desde Supabase**: Authentication → Users → Add user (email + contraseña, con _Auto Confirm_). Arranca como `caja`.
3. Para cambiar el rol de alguien, usá la página **Usuarios** (solo administradores) o el Table Editor → `perfiles` → `rol`.

> ⚠️ **Importante:** con el registro abierto, cualquier persona que pueda acceder al sitio puede crear su propia cuenta, incluso con rol `administrador`. Está pensado para una red interna o de confianza. Si el sistema va a quedar expuesto en Internet, eliminá la ruta `src/routes/registro/` y el botón del login, y gestioná los usuarios solo desde Supabase.

La sesión se maneja con cookies seguras vía Supabase Auth (`@supabase/ssr`).

## Inventario (administrador)

En **Productos**, el administrador puede:

- **Crear** productos (nombre, código de barra opcional, precio por unidad y stock en unidades). En el formulario se elige **cómo viene el producto**: por **unidad suelta**, por **bulto** o por **caja**. Si viene por bulto o caja se indica cuántas unidades trae (por ejemplo, 24), y el sistema guarda ese factor para vender y reponer por esa presentación.
- **Editar** nombre, código, precio, stock y la presentación (unidad, bulto o caja) desde el botón «Editar». Al cambiar de presentación, la que no se usa queda en 1.
- **Reponer stock** desde la columna Reponer: se elige la cantidad y la presentación (unidad, bulto o caja) y se suman las unidades equivalentes.
- **Ver el nivel de alerta**: todas las notificaciones de stock bajo se disparan cuando quedan **5 unidades o menos**; no hace falta configurarlo por producto.
- **Ver el stock en las tres formas**: la tabla tiene tres columnas separadas, **Unidades**, **Bultos** y **Cajas**. Las unidades son el stock total que se carga; los bultos y las cajas son las presentaciones completas que entran en ese stock (por ejemplo, 62 unidades con bultos y cajas de 24 muestran `62` unidades, `2` bultos y `2` cajas). Si el producto no se vende por bulto o caja, esa columna muestra `—`.
- **Eliminar** productos con confirmación.

Toda la validación se repite en el servidor (`src/routes/productos/+page.server.ts`): nombre obligatorio, precio entero ≥ 0 (sin centavos), stock entero ≥ 0, stock mínimo entero ≥ 0, presentación válida (unidad, bulto o caja) y, si viene por bulto o caja, un entero ≥ 2 de unidades. Las escrituras usan la sesión del usuario y las políticas RLS permiten escribir solo a administradores.

### Alertas de stock bajo

Cuando el stock de un producto queda en su mínimo o por debajo, el administrador recibe el aviso:

- **En el encabezado** aparece la insignia **⚠ Stock bajo: N** con la cantidad de productos que necesitan reposición.
- **En el inicio** se muestra un panel con los productos en alerta, su stock actual y su mínimo.
- **En Productos** se pueden ver solo los productos en alerta con el botón **Solo stock bajo** (o entrando con `?stock=bajo`), y cada fila muestra la etiqueta **Stock bajo** o **Agotado**.
- **Notificación del navegador**: el administrador puede activar **🔔 Activar avisos** en el encabezado. Mientras la app esté abierta, se consulta el stock cada minuto y se envía una notificación cuando un producto llega al mínimo (5 unidades por defecto). No se repite el aviso hasta que el producto se reponga y vuelva a bajar.

El aviso se calcula con la sesión del administrador apenas se carga o se actualiza una página, y también con la consulta automática cada minuto, así que se mantiene al día después de una venta, una reposición o una transferencia.

## Ventas (caja): registrar y imprimir el recibo

Todo se hace en una sola pantalla: en **Ventas** se arma un carrito buscando por nombre o código de barra. Cada producto se puede agregar por **unidad**, **bulto** o **caja** (según los factores cargados) y, si tiene precios al mayor, también por **bulto**, **caja** o **bandeja** con su precio especial. Cada línea permite cambiar la cantidad, quitar el producto y elegir el medio de pago. Al confirmar:

- La venta se registra con la función SQL `registrar_venta`, que **bloquea cada producto, verifica el stock en unidades y descuenta las unidades equivalentes a la presentación vendida en una sola transacción**: si un producto no alcanza, no se registra nada.
- El precio, el nombre y los factores se toman de la base (no del navegador), para evitar manipulaciones. Si la línea es al mayor, `registrar_venta` lee las unidades y el precio desde `precios_mayor`.
- La venta queda asociada al usuario y al almacén desde el que se vendió.
- Si el cliente quiere que figure en el comprobante, se cargan su **nombre** y su **cédula** (ambos opcionales) en el formulario de Ventas. Se guardan con la venta e imprimen en el recibo.

Para guardar esos datos hay que ejecutar `supabase/datos-cliente.sql` en el SQL Editor de Supabase: agrega las columnas `cliente_nombre` y `cliente_cedula` a `ventas` y recrea `registrar_venta` con los dos parámetros nuevos. Se puede correr más de una vez y no modifica las ventas anteriores.

Los medios de pago disponibles en Ventas son **Efectivo**, **Tarjeta**, **Transferencia**, **Pago móvil**, **Nequi** y **Bancolombia**. El desglose de Reportes, Cierres y el recibo impreso muestran la misma etiqueta. Para que los tres nuevos se puedan guardar, hay que ejecutar `supabase/medios-pago.sql` en el SQL Editor de Supabase: la tabla `ventas` y la función `registrar_venta` tenían un `CHECK` que solo aceptaba los tres medios originales. **Salidas de caja** sigue usando solo Efectivo, Tarjeta y Transferencia.

Después de registrar aparece el **recibo** con el número asignado, la fecha, quién atiende, el medio de pago, el nombre y la cédula del cliente (si se cargaron), el detalle de productos y el total. El comprobante se arma leyendo la venta **ya guardada** en la base (`src/lib/facturacion.ts`), así que la venta nunca se registra dos veces y lo impreso coincide con lo que quedó en la base, no con el carrito del navegador:

- **Imprimir recibo** abre el diálogo de impresión mostrando **solo el comprobante**: el menú y el resto de la pantalla quedan ocultos gracias a las reglas `@media print` de `src/routes/layout.css`.
- **Nueva venta** limpia la pantalla para empezar otra sin volver a registrar la anterior.

Si el cliente no quiere comprobante, se toca directamente **Nueva venta**: la venta ya quedó registrada y el stock descontado.

Para cambiar el nombre o la dirección que salen impresos, editá `src/lib/negocio.ts`.

> ⚠️ Es un **comprobante no fiscal** (no tiene CAE ni validez ante AFIP/ARCA). Sirve como constancia de venta interna del comercio.

> La antigua pantalla de **Facturación** se unificó con Ventas: `/facturacion` solo redirige a `/ventas`.

## Salidas de caja (caja)

En **Salidas de caja** la cajera registra el dinero o los productos que salen del local. Hay dos tipos:

- **Gasto / pago del local**: un pago que hizo la cajera con plata del local (hielo, limpieza, propina, un servicio…). Se carga el monto y el medio de pago.
- **Consumo interno**: uno o varios productos que retiró un dueño, familiar o empleado. Se elige el almacén, el producto, la presentación y la cantidad, y se van **agregando a una lista**. Al confirmar, el sistema descuenta del stock las unidades de todos los productos, igual que una venta.

Toda salida exige una **nota obligatoria** (el comentario) que diga quién retiró los productos, qué consumió o qué pago o gasto se hizo. La nota queda repetida en cada movimiento del historial junto con el usuario, el almacén y la fecha.

El **consumo interno** muestra el valor de referencia al precio de venta, pero **no afecta la caja**. Los **gastos en efectivo** sí se descuentan del total al cerrar la caja (los pagos con tarjeta o transferencia no tocan el efectivo). El gasto usa `registrar_salida_caja` y el consumo con varios productos usa `registrar_consumo_interno`; ambas funciones validan el rol `caja`, exigen la nota y descuentan el stock en una sola transacción (si un producto no alcanza, no se descuenta ninguno).

El rol `caja` registra las salidas y el rol `administrador` entra a **Salidas de caja** en modo consulta: ve todos los movimientos (gastos y consumos) con su comentario, el usuario, la fecha, el almacén, el monto y si ya quedaron dentro de un cierre. Puede filtrar por tipo y buscar por comentario o producto.

## Reportes (administrador)

En **Reportes** se muestra:

- **Corte de caja de hoy**: total vendido, cantidad de ventas, ticket promedio y desglose por medio de pago.
- **Historial** filtrable por **Hoy**, **últimos 7 días** o **últimos 30 días**, con total del período, cantidad de ventas, ticket promedio y el detalle de cada transacción (fecha, usuario, medio de pago, productos y total).

Los cortes se calculan con la zona horaria de Venezuela (`America/Caracas`, UTC-4).

## Cierre de caja

La sección **Cierre de caja** tiene dos vistas según el rol:

### Rol `caja`

Ve **todos los movimientos de facturación del local** que todavía no fueron cerrados, sin importar qué usuario los registró (la caja es compartida):

- Total vendido, cantidad de ventas, ticket promedio y desglose por **efectivo**, **tarjeta** y **transferencia**.
- Tabla con el detalle de cada movimiento: fecha y hora, cajero, medio de pago, productos y total.
- **Salidas de caja abiertas**: gastos en efectivo, consumo interno (valor de referencia) y el **neto en caja** (ventas menos gastos en efectivo), con el detalle de cada salida.

El botón **Cerrar caja** hace el cierre automático: pide confirmación y llama a la función SQL `cerrar_caja`, que en una sola transacción:

1. Calcula los totales de las ventas abiertas (`cierre_id` vacío).
2. Suma los **gastos en efectivo** de las salidas abiertas y calcula el **neto** (total de ventas menos esos gastos).
3. Guarda el cierre en `cierres_caja` (fecha, quién lo hizo, desde/hasta, cantidad, total, gastos, neto y desglose por medio de pago).
4. Marca esas ventas y esas salidas con el cierre, así el período siguiente arranca en cero.

Si no hay ventas ni salidas abiertas, el cierre se rechaza con el mensaje «No hay movimientos para cerrar.». Después de cerrar se puede **imprimir el ticket del cierre** (solo el comprobante, con el total de ventas, los gastos y el neto, y las mismas reglas `@media print`).

### Rol `administrador`

Solo consulta: no ve los movimientos abiertos ni el botón de cierre. Aparece el **historial de cierres agrupado por fecha**, con el total de ventas, los gastos en efectivo, el neto y la cantidad de ventas de cada día, y el desglose de cada cierre. El selector **Ordenar por fecha** permite ver primero los más recientes (por defecto) o los más antiguos. Incluye un **buscador por fecha**: se elige un día y se muestran solo los cierres de ese día (según la zona horaria de Venezuela), con un botón **Ver todos** para volver al historial completo. El filtro se hace en la base, así encuentra cierres aunque haya muchos registros.

Además, la misma página muestra la sección **Salidas de caja** con el historial de gastos y consumos internos, su comentario, quién los registró, el monto y el cierre al que pertenecen (o si siguen abiertos). El administrador también puede entrar desde la barra de navegación a **Salidas de caja**, que para su rol es una vista de solo lectura con filtros por tipo y búsqueda por comentario o producto.

El servidor valida el rol antes de cerrar: si un administrador intenta llamar a la acción, se rechaza con «Solo el rol de caja puede cerrar la caja.» (la función SQL aplica la misma regla).

### Cierres automáticos semanal y mensual

Además de los cierres diarios del cajero, el sistema genera dos cierres de período a partir de ellos:

- **Semanal**: todos los sábados a las **18:00** (hora de Venezuela).
- **Mensual**: el **último día de cada mes a las 23:59** (hora de Venezuela).

Antes de armar el cierre de período, el sistema **cierra las ventas y las salidas de caja que hayan quedado abiertas** (quedan registradas como «Sistema (automático)»), así no se pierde ninguna. Luego suma los cierres diarios desde el cierre anterior del mismo tipo y guarda el resultado en la tabla `cierres_periodo` con cantidad de cierres, ventas, total, gastos, neto y desglose por medio de pago. El período arranca donde terminó el anterior; si es el primero, arranca al inicio de la semana o del mes.

El administrador los ve en **Cierre de caja → Cierres automáticos**, debajo del historial diario.

La programación usa la extensión **`pg_cron`** de Supabase:

- `bodegon-cierre-semanal`: `0 22 * * 6` (UTC) = sábados 18:00 en Venezuela.
- `bodegon-cierre-mensual`: `59 3 * * *` (UTC) = 23:59 del día anterior en Venezuela; la función solo actúa si ese día es el último del mes.

Para activarla, en Supabase andá a **Database → Extensions**, buscá **`pg_cron`** y habilitala. Después volvé a ejecutar el bloque final de `supabase/correcciones.sql` (o todo el script, es idempotente) para crear los dos trabajos. Se pueden revisar en **Integrations → Cron** o con:

```sql
SELECT jobid, jobname, schedule, command, active FROM cron.job;
```

## Usuarios y accesos (administrador)

En **Usuarios** se listan todas las cuentas y se puede:

- **Cambiar el rol** entre `caja` y `administrador`. No se permite cambiarse el propio rol (para no quedar bloqueado); la base además impide dejar el sistema sin ningún administrador.
- **Eliminar una cuenta**. La base valida que seas administrador y borra la cuenta de Supabase Auth junto con su perfil; las ventas ya registradas se conservan. No se permite eliminar la propia cuenta ni dejar el sistema sin administradores. No requiere la `service_role` key.

## Seguridad

- **Leer** productos requiere sesión iniciada (política RLS `productos_lectura_autenticada`).
- **Escribir** productos (alta, edición, borrado y stock) requiere rol `administrador` (política `productos_admin_escritura`, que usa `es_administrador()`).
- **Ventas**: todos los usuarios autenticados ven las ventas del local (la caja es compartida). Las altas solo se hacen con `registrar_venta`, que es atómica, valida el stock y exige rol `caja`.
- **Perfiles**: cada usuario ve el propio; los administradores ven y editan todos. El rol se guarda en la base, no en el navegador.
- La `service_role` key es opcional y solo se usa al crear cuentas desde el servidor; nunca se envía al cliente. La eliminación de cuentas se hace con la función `eliminar_usuario`, que valida el rol en la base.

> Sin las políticas RLS aplicadas, cualquiera con la URL y la clave pública (viajan en el bundle del navegador) podría leer o modificar los datos por su cuenta. El script `supabase/correcciones.sql` bloquea exactamente eso: **ejecutalo una vez**.

## Developing

```sh
npm run dev

# o abrir el navegador automáticamente
npm run dev -- --open
```

## Building

```sh
npm run build
```

Podés previsualizar la versión de producción con `npm run preview`.

> Para desplegar la app, configurá un [adapter](https://svelte.dev/docs/kit/adapters) acorde a tu plataforma.
