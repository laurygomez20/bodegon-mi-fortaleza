-- ============================================================================
-- Ventas a crédito (fiados), clientes y cuentas por cobrar
--
-- Un fiado NO se guarda en `ventas`: descuenta stock, se anota como deuda del
-- cliente y aparece en Cuentas por cobrar. Los abonos sí se suman al cierre de
-- caja como ingreso y se aplican a los fiados más viejos primero (FIFO).
--
-- Se puede volver a ejecutar. Ejecutar DESPUÉS de correcciones.sql,
-- datos-cliente.sql, medios-pago.sql y tasa-ventas.sql.
-- ============================================================================

-- 1) Clientes. `limite_credito = NULL` significa sin límite (un cliente nuevo
--    creado desde la caja arranca así, hasta que el admin le ponga un tope).
CREATE TABLE IF NOT EXISTS public.clientes (
	-- `IDENTITY` solo admite enteros: los uuid se generan con gen_random_uuid().
	id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
	nombre text NOT NULL CHECK (length(btrim(nombre)) BETWEEN 1 AND 120),
	cedula text,
	limite_credito numeric(12, 2) CHECK (limite_credito IS NULL OR limite_credito >= 0),
	activo boolean NOT NULL DEFAULT true,
	creado_en timestamptz NOT NULL DEFAULT now(),
	actualizado_en timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS clientes_cedula_key
	ON public.clientes (cedula)
	WHERE cedula IS NOT NULL;

CREATE INDEX IF NOT EXISTS clientes_nombre_idx ON public.clientes (nombre);

ALTER TABLE public.clientes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "clientes_lectura" ON public.clientes;
CREATE POLICY "clientes_lectura" ON public.clientes
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.clientes TO authenticated;

-- 2) Fiados: una cabecera por compra fiada. `saldo` baja con cada abono.
CREATE TABLE IF NOT EXISTS public.fiados (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	cliente_id uuid NOT NULL REFERENCES public.clientes (id) ON DELETE RESTRICT,
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	almacen_id uuid REFERENCES public.almacenes (id) ON DELETE SET NULL,
	total numeric(12, 2) NOT NULL DEFAULT 0 CHECK (total >= 0),
	saldo numeric(12, 2) NOT NULL DEFAULT 0 CHECK (saldo >= 0 AND saldo <= total),
	nota text NOT NULL DEFAULT ''
);

CREATE INDEX IF NOT EXISTS fiados_cliente_idx ON public.fiados (cliente_id);
CREATE INDEX IF NOT EXISTS fiados_fecha_idx ON public.fiados (fecha DESC);
CREATE INDEX IF NOT EXISTS fiados_saldo_idx ON public.fiados (cliente_id, saldo);

ALTER TABLE public.fiados ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "fiados_lectura" ON public.fiados;
CREATE POLICY "fiados_lectura" ON public.fiados
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.fiados TO authenticated;

-- Copia del detalle al momento del fiado, igual que en `venta_items`.
CREATE TABLE IF NOT EXISTS public.fiado_items (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fiado_id bigint NOT NULL REFERENCES public.fiados (id) ON DELETE CASCADE,
	producto_id uuid REFERENCES public.productos (id) ON DELETE SET NULL,
	nombre text NOT NULL,
	cantidad integer NOT NULL CHECK (cantidad > 0),
	precio_unitario numeric(12, 2) NOT NULL CHECK (precio_unitario >= 0),
	presentacion text NOT NULL CHECK (presentacion IN ('unidad', 'bulto', 'caja', 'bandeja')),
	unidades integer NOT NULL CHECK (unidades > 0),
	precio_mayor_id uuid REFERENCES public.precios_mayor (id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS fiado_items_fiado_idx ON public.fiado_items (fiado_id);

ALTER TABLE public.fiado_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "fiado_items_lectura" ON public.fiado_items;
CREATE POLICY "fiado_items_lectura" ON public.fiado_items
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.fiado_items TO authenticated;

-- 3) Abonos. Se vinculan al cierre de caja para sumar como ingreso.
CREATE TABLE IF NOT EXISTS public.abonos_cliente (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	cliente_id uuid NOT NULL REFERENCES public.clientes (id) ON DELETE RESTRICT,
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	monto numeric(12, 2) NOT NULL CHECK (monto > 0),
	medio_pago text NOT NULL DEFAULT 'efectivo',
	nota text NOT NULL DEFAULT '',
	cierre_id bigint REFERENCES public.cierres_caja (id) ON DELETE SET NULL
);

-- Si la tabla ya existía de una ejecución parcial, se asegura el vínculo.
ALTER TABLE public.abonos_cliente
	ADD COLUMN IF NOT EXISTS cierre_id bigint REFERENCES public.cierres_caja (id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS abonos_cliente_fecha_idx ON public.abonos_cliente (fecha DESC);
CREATE INDEX IF NOT EXISTS abonos_cliente_cliente_idx ON public.abonos_cliente (cliente_id);
CREATE INDEX IF NOT EXISTS abonos_cliente_cierre_idx ON public.abonos_cliente (cierre_id);

ALTER TABLE public.abonos_cliente ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "abonos_cliente_lectura" ON public.abonos_cliente;
CREATE POLICY "abonos_cliente_lectura" ON public.abonos_cliente
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.abonos_cliente TO authenticated;

-- Cómo se repartió cada abono entre los fiados pendientes.
CREATE TABLE IF NOT EXISTS public.abono_aplicaciones (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	abono_id bigint NOT NULL REFERENCES public.abonos_cliente (id) ON DELETE CASCADE,
	fiado_id bigint NOT NULL REFERENCES public.fiados (id) ON DELETE RESTRICT,
	monto numeric(12, 2) NOT NULL CHECK (monto > 0)
);

CREATE UNIQUE INDEX IF NOT EXISTS abono_aplicaciones_abono_fiado_key
	ON public.abono_aplicaciones (abono_id, fiado_id);
CREATE INDEX IF NOT EXISTS abono_aplicaciones_fiado_idx ON public.abono_aplicaciones (fiado_id);

ALTER TABLE public.abono_aplicaciones ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "abono_aplicaciones_lectura" ON public.abono_aplicaciones;
CREATE POLICY "abono_aplicaciones_lectura" ON public.abono_aplicaciones
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.abono_aplicaciones TO authenticated;

-- Los cierres guardan cuánto se cobró de deudas en el período.
ALTER TABLE public.cierres_caja
	ADD COLUMN IF NOT EXISTS abonos numeric(12, 2) NOT NULL DEFAULT 0;
ALTER TABLE public.cierres_periodo
	ADD COLUMN IF NOT EXISTS abonos numeric(12, 2) NOT NULL DEFAULT 0;

-- 4) Alta de clientes: la puede hacer caja o administrador. Si ya existe una
--    cédula, se reutiliza ese cliente en lugar de duplicarlo.
DROP FUNCTION IF EXISTS public.crear_cliente(text, text);

CREATE OR REPLACE FUNCTION public.crear_cliente(
	p_nombre text,
	p_cedula text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_nombre text := btrim(coalesce(p_nombre, ''));
	v_cedula text := nullif(btrim(coalesce(p_cedula, '')), '');
	v_id uuid;
	v_existia boolean := false;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para crear un cliente.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol IN ('caja', 'administrador')
	) THEN
		RAISE EXCEPTION 'Solo el personal autorizado puede crear clientes.';
	END IF;

	IF length(v_nombre) = 0 THEN
		RAISE EXCEPTION 'Ingresá el nombre del cliente.';
	END IF;

	IF v_cedula IS NOT NULL THEN
		SELECT c.id INTO v_id
		FROM public.clientes c
		WHERE c.cedula = v_cedula;

		IF FOUND THEN
			v_existia := true;
		END IF;
	END IF;

	IF NOT v_existia THEN
		INSERT INTO public.clientes (nombre, cedula)
		VALUES (v_nombre, v_cedula)
		RETURNING id INTO v_id;
	END IF;

	RETURN jsonb_build_object(
		'cliente_id', v_id,
		'nombre', v_nombre,
		'cedula', v_cedula,
		'ya_existia', v_existia
	);
END;
$$;

REVOKE ALL ON FUNCTION public.crear_cliente(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.crear_cliente(text, text) TO authenticated;

-- 5) Edición del límite de crédito: solo administradores. NULL = sin límite.
DROP FUNCTION IF EXISTS public.actualizar_cliente(uuid, numeric, boolean);

CREATE OR REPLACE FUNCTION public.actualizar_cliente(
	p_cliente_id uuid,
	p_limite_credito numeric DEFAULT NULL,
	p_activo boolean DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_limite numeric(12, 2);
BEGIN
	IF auth.uid() IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para editar clientes.';
	END IF;

	IF NOT public.es_administrador() THEN
		RAISE EXCEPTION 'Solo un administrador puede cambiar el límite de crédito.';
	END IF;

	IF p_limite_credito IS NOT NULL AND p_limite_credito < 0 THEN
		RAISE EXCEPTION 'El límite de crédito debe ser mayor o igual a 0.';
	END IF;

	v_limite := round(p_limite_credito, 2);

	UPDATE public.clientes c
	SET limite_credito = v_limite,
		activo = coalesce(p_activo, c.activo),
		actualizado_en = now()
	WHERE c.id = p_cliente_id;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'No se encontró el cliente.';
	END IF;

	RETURN jsonb_build_object(
		'cliente_id', p_cliente_id,
		'limite_credito', v_limite
	);
END;
$$;

REVOKE ALL ON FUNCTION public.actualizar_cliente(uuid, numeric, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.actualizar_cliente(uuid, numeric, boolean) TO authenticated;

-- 6) Fiado atómico: mismas validaciones de stock que `registrar_venta`, pero
--    escribe en `fiados`/`fiado_items` y jamás en `ventas`.
DROP FUNCTION IF EXISTS public.registrar_fiado(jsonb, uuid, uuid, text);

CREATE OR REPLACE FUNCTION public.registrar_fiado(
	p_items jsonb,
	p_cliente_id uuid,
	p_almacen uuid DEFAULT NULL,
	p_nota text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_item jsonb;
	v_producto_id uuid;
	v_cantidad integer;
	v_nombre text;
	v_precio numeric(12, 2);
	v_stock integer;
	v_presentacion text;
	v_factor integer;
	v_unidades integer;
	v_precio_presentacion numeric(12, 2);
	v_unidades_por_bulto integer;
	v_unidades_por_caja integer;
	v_precio_mayor_id uuid;
	v_total numeric(12, 2) := 0;
	v_fiado_id bigint;
	v_central uuid;
	v_almacen uuid;
	v_almacen_tipo text;
	v_cliente_nombre text;
	v_limite numeric(12, 2);
	v_activo boolean;
	v_deuda numeric(12, 2);
	v_nota text := btrim(coalesce(p_nota, ''));
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para registrar un fiado.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol = 'caja'
	) THEN
		RAISE EXCEPTION 'Solo el rol de caja puede registrar fiados.';
	END IF;

	IF p_cliente_id IS NULL THEN
		RAISE EXCEPTION 'Elegí o ingresá un cliente para fiar.';
	END IF;

	-- Se bloquea el cliente para que un abono o un fiado simultáneo no dejen
	-- un límite inconsistente.
	SELECT c.nombre, c.limite_credito, c.activo
	INTO v_cliente_nombre, v_limite, v_activo
	FROM public.clientes c
	WHERE c.id = p_cliente_id
	FOR UPDATE;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El cliente elegido ya no existe.';
	END IF;

	IF NOT v_activo THEN
		RAISE EXCEPTION 'Ese cliente está inactivo. Pedile al administrador que lo active.';
	END IF;

	IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
		RAISE EXCEPTION 'El fiado no tiene productos.';
	END IF;

	SELECT a.id INTO v_central
	FROM public.almacenes a
	WHERE a.tipo = 'central'
	LIMIT 1;

	IF v_central IS NULL THEN
		RAISE EXCEPTION 'No hay un almacén principal configurado.';
	END IF;

	v_almacen := coalesce(p_almacen, v_central);

	SELECT a.tipo INTO v_almacen_tipo
	FROM public.almacenes a
	WHERE a.id = v_almacen AND a.activo;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El almacén elegido no existe o está inactivo.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.fiados
		(cliente_id, usuario_id, usuario_email, almacen_id, total, saldo, nota)
	VALUES
		(p_cliente_id, v_usuario, v_email, v_almacen, 0, 0, left(v_nota, 200))
	RETURNING id INTO v_fiado_id;

	FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
	LOOP
		IF jsonb_typeof(v_item->'cantidad') <> 'number' THEN
			RAISE EXCEPTION 'La cantidad de un producto no es válida.';
		END IF;

		v_cantidad := (v_item->>'cantidad')::integer;

		IF v_cantidad IS NULL OR v_cantidad <= 0 THEN
			RAISE EXCEPTION 'La cantidad de un producto debe ser mayor a 0.';
		END IF;

		v_producto_id := (v_item->>'producto_id')::uuid;

		SELECT p.nombre, p.precio, p.stock, p.unidades_por_bulto, p.unidades_por_caja
		INTO v_nombre, v_precio, v_stock, v_unidades_por_bulto, v_unidades_por_caja
		FROM public.productos p
		WHERE p.id = v_producto_id
		FOR UPDATE;

		IF NOT FOUND THEN
			RAISE EXCEPTION 'Uno de los productos del fiado ya no existe.';
		END IF;

		v_precio_mayor_id := nullif(v_item->>'precio_mayor_id', '')::uuid;

		IF v_precio_mayor_id IS NOT NULL THEN
			SELECT pm.unidades, pm.precio, pm.presentacion
			INTO v_factor, v_precio_presentacion, v_presentacion
			FROM public.precios_mayor pm
			WHERE pm.id = v_precio_mayor_id AND pm.producto_id = v_producto_id
			FOR SHARE;

			IF NOT FOUND THEN
				RAISE EXCEPTION 'El precio al mayor elegido ya no existe para ese producto.';
			END IF;

			v_factor := greatest(coalesce(v_factor, 1), 1);
		ELSE
			v_presentacion := coalesce(v_item->>'presentacion', 'unidad');
			IF v_presentacion NOT IN ('unidad', 'bulto', 'caja') THEN
				RAISE EXCEPTION 'La presentación de un producto no es válida.';
			END IF;

			v_factor := CASE v_presentacion
				WHEN 'bulto' THEN greatest(coalesce(v_unidades_por_bulto, 1), 1)
				WHEN 'caja' THEN greatest(coalesce(v_unidades_por_caja, 1), 1)
				ELSE 1
			END;

			v_precio_presentacion := v_precio * v_factor;
		END IF;

		v_unidades := v_cantidad * v_factor;

		IF v_almacen = v_central THEN
			IF v_stock < v_unidades THEN
				RAISE EXCEPTION 'No hay stock suficiente de «%» en la sede principal (disponible: % unidades).', v_nombre, v_stock;
			END IF;

			UPDATE public.productos
			SET stock = stock - v_unidades
			WHERE id = v_producto_id;
		ELSE
			SELECT e.stock INTO v_stock
			FROM public.existencias e
			WHERE e.almacen_id = v_almacen AND e.producto_id = v_producto_id
			FOR UPDATE;

			IF NOT FOUND THEN
				v_stock := 0;
			END IF;

			IF v_stock < v_unidades THEN
				RAISE EXCEPTION 'No hay stock suficiente de «%» en el puesto (disponible: % unidades).', v_nombre, v_stock;
			END IF;

			UPDATE public.existencias
			SET stock = stock - v_unidades, actualizado_en = now()
			WHERE almacen_id = v_almacen AND producto_id = v_producto_id;
		END IF;

		INSERT INTO public.fiado_items
			(fiado_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades, precio_mayor_id)
		VALUES
			(v_fiado_id, v_producto_id, v_nombre, v_cantidad, v_precio_presentacion, v_presentacion, v_factor, v_precio_mayor_id);

		v_total := v_total + (v_precio_presentacion * v_cantidad);
	END LOOP;

	UPDATE public.fiados
	SET total = v_total, saldo = v_total
	WHERE id = v_fiado_id;

	-- El límite se revisa con la deuda ya actualizada: si se pasa, se
	-- descarta todo el fiado (incluido el descuento de stock).
	SELECT coalesce(sum(f.saldo), 0) INTO v_deuda
	FROM public.fiados f
	WHERE f.cliente_id = p_cliente_id;

	IF v_limite IS NOT NULL AND v_deuda > v_limite THEN
		RAISE EXCEPTION 'El fiado supera el límite de crédito de %. Deuda actual: %.', v_cliente_nombre, v_deuda;
	END IF;

	RETURN jsonb_build_object(
		'fiado_id', v_fiado_id,
		'cliente_id', p_cliente_id,
		'cliente_nombre', v_cliente_nombre,
		'total', v_total,
		'saldo', v_deuda
	);
END;
$$;

REVOKE ALL ON FUNCTION public.registrar_fiado(jsonb, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_fiado(jsonb, uuid, uuid, text) TO authenticated;

-- 7) Abono: lo registran caja o administrador, se reparte FIFO entre los
--    fiados con saldo y queda pendiente hasta el próximo cierre de caja.
DROP FUNCTION IF EXISTS public.registrar_abono(uuid, numeric, text, text);

CREATE OR REPLACE FUNCTION public.registrar_abono(
	p_cliente_id uuid,
	p_monto numeric,
	p_medio_pago text DEFAULT 'efectivo',
	p_nota text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_monto numeric(12, 2);
	v_medio text := lower(btrim(coalesce(p_medio_pago, 'efectivo')));
	v_nota text := btrim(coalesce(p_nota, ''));
	v_cliente_nombre text;
	v_deuda numeric(12, 2);
	v_abono_id bigint;
	v_restante numeric(12, 2);
	v_fiado record;
	v_aplicado numeric(12, 2);
	v_saldo numeric(12, 2);
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para registrar un abono.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol IN ('caja', 'administrador')
	) THEN
		RAISE EXCEPTION 'Solo el personal autorizado puede registrar abonos.';
	END IF;

	IF p_cliente_id IS NULL THEN
		RAISE EXCEPTION 'Elegí un cliente para registrar el abono.';
	END IF;

	IF v_medio NOT IN ('efectivo', 'tarjeta', 'transferencia', 'movil', 'nequi', 'bancolombia') THEN
		RAISE EXCEPTION 'Elegí un medio de pago válido para el abono.';
	END IF;

	v_monto := round(p_monto, 2);
	IF v_monto IS NULL OR v_monto <= 0 THEN
		RAISE EXCEPTION 'El abono debe ser un monto mayor a 0.';
	END IF;

	SELECT c.nombre INTO v_cliente_nombre
	FROM public.clientes c
	WHERE c.id = p_cliente_id
	FOR UPDATE;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El cliente elegido ya no existe.';
	END IF;

	-- Mismo orden de bloqueo que `registrar_fiado` (cliente → fiados).
	PERFORM 1
	FROM public.fiados f
	WHERE f.cliente_id = p_cliente_id AND f.saldo > 0
	FOR UPDATE;

	SELECT coalesce(sum(f.saldo), 0) INTO v_deuda
	FROM public.fiados f
	WHERE f.cliente_id = p_cliente_id;

	IF v_deuda <= 0 THEN
		RAISE EXCEPTION '% no tiene deuda pendiente.', v_cliente_nombre;
	END IF;

	IF v_monto > v_deuda + 0.01 THEN
		RAISE EXCEPTION 'El abono (%) supera la deuda de % (%).', v_monto, v_cliente_nombre, v_deuda;
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.abonos_cliente
		(cliente_id, usuario_id, usuario_email, monto, medio_pago, nota)
	VALUES
		(p_cliente_id, v_usuario, v_email, least(v_monto, v_deuda), v_medio, left(v_nota, 200))
	RETURNING id INTO v_abono_id;

	v_restante := least(v_monto, v_deuda);

	FOR v_fiado IN
		SELECT f.id, f.saldo
		FROM public.fiados f
		WHERE f.cliente_id = p_cliente_id AND f.saldo > 0
		ORDER BY f.fecha, f.id
		FOR UPDATE
	LOOP
		EXIT WHEN v_restante <= 0;

		v_aplicado := least(v_fiado.saldo, v_restante);
		IF v_aplicado <= 0 THEN
			CONTINUE;
		END IF;

		INSERT INTO public.abono_aplicaciones (abono_id, fiado_id, monto)
		VALUES (v_abono_id, v_fiado.id, v_aplicado);

		UPDATE public.fiados
		SET saldo = saldo - v_aplicado
		WHERE id = v_fiado.id;

		v_restante := v_restante - v_aplicado;
	END LOOP;

	IF v_restante > 0.01 THEN
		RAISE EXCEPTION 'No se pudo aplicar todo el abono. Reintentá.';
	END IF;

	SELECT coalesce(sum(f.saldo), 0) INTO v_saldo
	FROM public.fiados f
	WHERE f.cliente_id = p_cliente_id;

	RETURN jsonb_build_object(
		'abono_id', v_abono_id,
		'cliente_id', p_cliente_id,
		'cliente_nombre', v_cliente_nombre,
		'monto', least(v_monto, v_deuda),
		'saldo', v_saldo
	);
END;
$$;

REVOKE ALL ON FUNCTION public.registrar_abono(uuid, numeric, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_abono(uuid, numeric, text, text) TO authenticated;

-- ============================================================================
-- 8) Cierres con abonos. Se reemplazan las tres funciones del script anterior
--    para que los abonos cuenten como ingreso y queden marcados con el cierre.
--    ventas, resumen_ventas y reportes NO se modifican: los fiados siguen
--    fuera de las ventas.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.cerrar_caja()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_cantidad integer;
	v_total numeric(12, 2);
	v_abonos numeric(12, 2);
	v_gastos numeric(12, 2);
	v_conversiones numeric(12, 2);
	v_neto numeric(12, 2);
	v_desde timestamptz;
	v_desde_salidas timestamptz;
	v_desde_conversiones timestamptz;
	v_desde_abonos timestamptz;
	v_hasta timestamptz := now();
	v_detalle jsonb;
	v_cierre_id bigint;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para cerrar la caja.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol = 'caja'
	) THEN
		RAISE EXCEPTION 'Solo el rol de caja puede cerrar la caja.';
	END IF;

	PERFORM pg_advisory_xact_lock(hashtext('bodegon_cierre_caja'));

	SELECT count(*), coalesce(sum(total), 0), min(fecha)
	INTO v_cantidad, v_total, v_desde
	FROM public.ventas
	WHERE cierre_id IS NULL;

	SELECT
		coalesce(sum(monto) FILTER (WHERE tipo = 'gasto' AND medio_pago = 'efectivo'), 0),
		min(fecha)
	INTO v_gastos, v_desde_salidas
	FROM public.salidas_caja
	WHERE cierre_id IS NULL;

	SELECT coalesce(sum(monto_cop), 0), min(fecha)
	INTO v_conversiones, v_desde_conversiones
	FROM public.conversiones_moneda
	WHERE cierre_id IS NULL;

	SELECT coalesce(sum(monto), 0), min(fecha)
	INTO v_abonos, v_desde_abonos
	FROM public.abonos_cliente
	WHERE cierre_id IS NULL;

	IF v_cantidad = 0
		AND NOT EXISTS (SELECT 1 FROM public.salidas_caja WHERE cierre_id IS NULL)
		AND v_conversiones = 0
		AND v_abonos = 0 THEN
		RAISE EXCEPTION 'No hay movimientos para cerrar.';
	END IF;

	v_desde := least(v_desde, v_desde_salidas, v_desde_conversiones, v_desde_abonos);
	v_neto := v_total + v_abonos - v_gastos - v_conversiones;

	SELECT coalesce(
		jsonb_agg(
			jsonb_build_object('medio_pago', medio_pago, 'cantidad', cantidad, 'total', total)
			ORDER BY medio_pago
		),
		'[]'::jsonb
	)
	INTO v_detalle
	FROM (
		SELECT medio_pago, count(*) AS cantidad, sum(total) AS total
		FROM public.ventas
		WHERE cierre_id IS NULL
		GROUP BY medio_pago
	) AS por_medio;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.cierres_caja
		(usuario_id, usuario_email, desde, hasta, cantidad, total, abonos, gastos, conversiones, neto, detalle)
	VALUES
		(v_usuario, v_email, v_desde, v_hasta, v_cantidad, v_total, v_abonos, v_gastos, v_conversiones, v_neto, v_detalle)
	RETURNING id INTO v_cierre_id;

	UPDATE public.ventas SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.salidas_caja SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.conversiones_moneda SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.abonos_cliente SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;

	RETURN jsonb_build_object(
		'id', v_cierre_id,
		'fecha', v_hasta,
		'usuario_email', v_email,
		'desde', v_desde,
		'hasta', v_hasta,
		'cantidad', v_cantidad,
		'total', v_total,
		'abonos', v_abonos,
		'gastos', v_gastos,
		'conversiones', v_conversiones,
		'neto', v_neto,
		'detalle', v_detalle
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.cerrar_caja() TO authenticated;

CREATE OR REPLACE FUNCTION public.cerrar_caja_automatico()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_cantidad integer;
	v_total numeric(12, 2);
	v_abonos numeric(12, 2);
	v_gastos numeric(12, 2);
	v_conversiones numeric(12, 2);
	v_neto numeric(12, 2);
	v_desde timestamptz;
	v_desde_salidas timestamptz;
	v_desde_conversiones timestamptz;
	v_desde_abonos timestamptz;
	v_detalle jsonb;
	v_cierre_id bigint;
	v_hasta timestamptz := now();
BEGIN
	SELECT count(*), coalesce(sum(total), 0), min(fecha)
	INTO v_cantidad, v_total, v_desde
	FROM public.ventas
	WHERE cierre_id IS NULL;

	SELECT
		coalesce(sum(monto) FILTER (WHERE tipo = 'gasto' AND medio_pago = 'efectivo'), 0),
		min(fecha)
	INTO v_gastos, v_desde_salidas
	FROM public.salidas_caja
	WHERE cierre_id IS NULL;

	SELECT coalesce(sum(monto_cop), 0), min(fecha)
	INTO v_conversiones, v_desde_conversiones
	FROM public.conversiones_moneda
	WHERE cierre_id IS NULL;

	SELECT coalesce(sum(monto), 0), min(fecha)
	INTO v_abonos, v_desde_abonos
	FROM public.abonos_cliente
	WHERE cierre_id IS NULL;

	IF v_cantidad = 0
		AND NOT EXISTS (SELECT 1 FROM public.salidas_caja WHERE cierre_id IS NULL)
		AND v_conversiones = 0
		AND v_abonos = 0 THEN
		RETURN jsonb_build_object('cerrado', false);
	END IF;

	v_desde := least(v_desde, v_desde_salidas, v_desde_conversiones, v_desde_abonos);
	v_neto := v_total + v_abonos - v_gastos - v_conversiones;

	SELECT coalesce(
		jsonb_agg(
			jsonb_build_object('medio_pago', medio_pago, 'cantidad', cantidad, 'total', total)
			ORDER BY medio_pago
		),
		'[]'::jsonb
	)
	INTO v_detalle
	FROM (
		SELECT medio_pago, count(*) AS cantidad, sum(total) AS total
		FROM public.ventas
		WHERE cierre_id IS NULL
		GROUP BY medio_pago
	) AS por_medio;

	INSERT INTO public.cierres_caja
		(usuario_id, usuario_email, desde, hasta, cantidad, total, abonos, gastos, conversiones, neto, detalle)
	VALUES
		(NULL, 'Sistema (automático)', v_desde, v_hasta, v_cantidad, v_total, v_abonos, v_gastos, v_conversiones, v_neto, v_detalle)
	RETURNING id INTO v_cierre_id;

	UPDATE public.ventas SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.salidas_caja SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.conversiones_moneda SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.abonos_cliente SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;

	RETURN jsonb_build_object(
		'cerrado', true,
		'id', v_cierre_id,
		'cantidad', v_cantidad,
		'total', v_total,
		'abonos', v_abonos,
		'gastos', v_gastos,
		'conversiones', v_conversiones,
		'neto', v_neto
	);
END;
$$;

REVOKE ALL ON FUNCTION public.cerrar_caja_automatico() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.generar_cierre_periodo(
	p_tipo text,
	p_hasta timestamptz DEFAULT now()
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_desde timestamptz;
	v_hasta timestamptz := coalesce(p_hasta, now());
	v_cierres integer;
	v_ventas integer;
	v_total numeric(12, 2);
	v_abonos numeric(12, 2);
	v_gastos numeric(12, 2);
	v_conversiones numeric(12, 2);
	v_neto numeric(12, 2);
	v_detalle jsonb;
	v_id bigint;
BEGIN
	IF p_tipo NOT IN ('semanal', 'mensual') THEN
		RAISE EXCEPTION 'Tipo de cierre inválido: %.', p_tipo;
	END IF;

	SELECT c.hasta
	INTO v_desde
	FROM public.cierres_periodo c
	WHERE c.tipo = p_tipo AND c.hasta < v_hasta
	ORDER BY c.hasta DESC
	LIMIT 1;

	IF v_desde IS NULL THEN
		v_desde := (
			date_trunc(
				CASE WHEN p_tipo = 'semanal' THEN 'week' ELSE 'month' END,
				v_hasta AT TIME ZONE 'America/Caracas'
			) AT TIME ZONE 'America/Caracas'
		);
	END IF;

	SELECT count(*), coalesce(sum(cantidad), 0), coalesce(sum(total), 0),
		coalesce(sum(abonos), 0), coalesce(sum(gastos), 0),
		coalesce(sum(conversiones), 0), coalesce(sum(neto), 0)
	INTO v_cierres, v_ventas, v_total, v_abonos, v_gastos, v_conversiones, v_neto
	FROM public.cierres_caja
	WHERE fecha > v_desde AND fecha <= v_hasta;

	IF v_cierres = 0 THEN
		RETURN jsonb_build_object(
			'creado', false,
			'motivo', 'No hay cierres diarios en el período.',
			'desde', v_desde,
			'hasta', v_hasta
		);
	END IF;

	SELECT coalesce(
		jsonb_agg(
			jsonb_build_object('medio_pago', medio_pago, 'cantidad', cantidad, 'total', total)
			ORDER BY medio_pago
		),
		'[]'::jsonb
	)
	INTO v_detalle
	FROM (
		SELECT d->>'medio_pago' AS medio_pago,
			sum((d->>'cantidad')::integer) AS cantidad,
			sum((d->>'total')::numeric) AS total
		FROM public.cierres_caja c
		CROSS JOIN LATERAL jsonb_array_elements(c.detalle) AS d
		WHERE c.fecha > v_desde AND c.fecha <= v_hasta
		GROUP BY d->>'medio_pago'
	) AS por_medio;

	INSERT INTO public.cierres_periodo
		(tipo, desde, hasta, cierres, ventas, total, abonos, gastos, conversiones, neto, detalle)
	VALUES
		(p_tipo, v_desde, v_hasta, v_cierres, v_ventas, v_total, v_abonos, v_gastos, v_conversiones, v_neto, v_detalle)
	RETURNING id INTO v_id;

	RETURN jsonb_build_object(
		'creado', true,
		'id', v_id,
		'tipo', p_tipo,
		'desde', v_desde,
		'hasta', v_hasta,
		'cierres', v_cierres,
		'ventas', v_ventas,
		'total', v_total,
		'abonos', v_abonos,
		'gastos', v_gastos,
		'conversiones', v_conversiones,
		'neto', v_neto,
		'detalle', v_detalle
	);
END;
$$;

REVOKE ALL ON FUNCTION public.generar_cierre_periodo(text, timestamptz) FROM PUBLIC, anon, authenticated;
