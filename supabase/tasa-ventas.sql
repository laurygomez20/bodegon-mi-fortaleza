-- ============================================================================
-- Tasa de ventas: equivalente en bolívares de las ventas con pago digital
--
-- El administrador carga una tasa de ventas por día, separada de la tasa de
-- cambio usada en «Cambio de moneda». Al facturar con tarjeta, transferencia
-- o pago móvil, la base divide el total de la factura (COP) por esa tasa y
-- guarda el resultado en bolívares (VES) junto con la tasa utilizada.
--
-- Se puede volver a ejecutar: no modifica las ventas ya registradas (las
-- columnas nuevas quedan en NULL en esas filas).
--
-- Ejecutar DESPUÉS de correcciones.sql, datos-cliente.sql y medios-pago.sql.
-- ============================================================================

-- 1) Tasa de ventas por fecha (hora de Venezuela), cargada solo por admin.
CREATE TABLE IF NOT EXISTS public.tasas_venta (
	fecha date PRIMARY KEY DEFAULT (now() AT TIME ZONE 'America/Caracas')::date,
	tasa numeric(16, 6) NOT NULL CHECK (tasa > 0),
	registrado_por uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	registrado_email text,
	creado_en timestamptz NOT NULL DEFAULT now(),
	actualizado_en timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.tasas_venta ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "tasas_venta_lectura" ON public.tasas_venta;
CREATE POLICY "tasas_venta_lectura" ON public.tasas_venta
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.tasas_venta TO authenticated;

-- 2) Cada venta conserva la tasa que se usó y su total en bolívares.
--    Si no había tasa cargada, ambos quedan en NULL y la venta se hace igual.
ALTER TABLE public.ventas
	ADD COLUMN IF NOT EXISTS tasa_venta numeric(16, 6),
	ADD COLUMN IF NOT EXISTS total_ves numeric(16, 2);

ALTER TABLE public.ventas DROP CONSTRAINT IF EXISTS ventas_tasa_venta_check;
ALTER TABLE public.ventas
	ADD CONSTRAINT ventas_tasa_venta_check CHECK (tasa_venta IS NULL OR tasa_venta > 0);

ALTER TABLE public.ventas DROP CONSTRAINT IF EXISTS ventas_total_ves_check;
ALTER TABLE public.ventas
	ADD CONSTRAINT ventas_total_ves_check CHECK (total_ves IS NULL OR total_ves >= 0);

-- Por si este script se corre en una instalación que todavía no ejecutó
-- medios-pago.sql: la restricción debe aceptar los seis medios de la app.
DO $$
DECLARE
	v_restriccion text;
BEGIN
	FOR v_restriccion IN
		SELECT conname
		FROM pg_constraint
		WHERE conrelid = 'public.ventas'::regclass
			AND contype = 'c'
			AND conname LIKE 'ventas_medio_pago%'
	LOOP
		EXECUTE format('ALTER TABLE public.ventas DROP CONSTRAINT %I', v_restriccion);
	END LOOP;
END $$;

ALTER TABLE public.ventas
	ADD CONSTRAINT ventas_medio_pago_check
	CHECK (medio_pago IN (
		'efectivo', 'tarjeta', 'transferencia', 'movil', 'nequi', 'bancolombia'
	));

-- 3) Carga o reemplaza la tasa de ventas del día. Solo administradores.
DROP FUNCTION IF EXISTS public.guardar_tasa_venta(numeric);
DROP FUNCTION IF EXISTS public.guardar_tasa_venta(numeric, date);

CREATE OR REPLACE FUNCTION public.guardar_tasa_venta(
	p_tasa numeric,
	p_fecha date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_fecha date := coalesce(p_fecha, (now() AT TIME ZONE 'America/Caracas')::date);
	v_tasa numeric(16, 6);
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para cargar la tasa de ventas.';
	END IF;

	IF NOT public.es_administrador() THEN
		RAISE EXCEPTION 'Solo un administrador puede cargar la tasa de ventas.';
	END IF;

	IF p_tasa IS NULL OR p_tasa <= 0 THEN
		RAISE EXCEPTION 'La tasa de ventas debe ser un número mayor a 0 (COP por bolívar).';
	END IF;

	v_tasa := round(p_tasa, 6);
	IF v_tasa <= 0 THEN
		RAISE EXCEPTION 'La tasa es demasiado chica. Usá al menos 0,000001.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.tasas_venta
		(fecha, tasa, registrado_por, registrado_email, creado_en, actualizado_en)
	VALUES
		(v_fecha, v_tasa, v_usuario, v_email, now(), now())
	ON CONFLICT (fecha) DO UPDATE
	SET tasa = excluded.tasa,
		registrado_por = excluded.registrado_por,
		registrado_email = excluded.registrado_email,
		actualizado_en = now();

	RETURN jsonb_build_object(
		'fecha', v_fecha,
		'tasa', v_tasa,
		'registrado_email', v_email
	);
END;
$$;

REVOKE ALL ON FUNCTION public.guardar_tasa_venta(numeric, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.guardar_tasa_venta(numeric, date) TO authenticated;

-- 4) Venta atómica con el equivalente en bolívares.
--    Igual que la versión anterior, pero lee la tasa de ventas del día desde
--    la base (no confía en el navegador) y la guarda con la venta. Solo se
--    aplica a tarjeta, transferencia y pago móvil.
DROP FUNCTION IF EXISTS public.registrar_venta(jsonb, text);
DROP FUNCTION IF EXISTS public.registrar_venta(jsonb, text, uuid);
DROP FUNCTION IF EXISTS public.registrar_venta(jsonb, text, uuid, text, text);

CREATE OR REPLACE FUNCTION public.registrar_venta(
	items jsonb,
	medio text,
	almacen uuid DEFAULT NULL,
	cliente_nombre text DEFAULT NULL,
	cliente_cedula text DEFAULT NULL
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
	v_venta_id bigint;
	v_central uuid;
	v_almacen uuid;
	v_almacen_tipo text;
	v_tasa_venta numeric(16, 6);
	v_total_ves numeric(16, 2);
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para registrar una venta.';
	END IF;

	-- Solo el rol de caja vende y factura; el administrador no.
	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol = 'caja'
	) THEN
		RAISE EXCEPTION 'Solo el rol de caja puede registrar ventas.';
	END IF;

	IF medio IS NULL OR medio NOT IN ('efectivo', 'tarjeta', 'transferencia', 'movil', 'nequi', 'bancolombia') THEN
		RAISE EXCEPTION 'Elegí un medio de pago válido.';
	END IF;

	IF items IS NULL OR jsonb_typeof(items) <> 'array' OR jsonb_array_length(items) = 0 THEN
		RAISE EXCEPTION 'La venta no tiene productos.';
	END IF;

	SELECT a.id INTO v_central
	FROM public.almacenes a
	WHERE a.tipo = 'central'
	LIMIT 1;

	IF v_central IS NULL THEN
		RAISE EXCEPTION 'No hay un almacén principal configurado.';
	END IF;

	v_almacen := coalesce(almacen, v_central);

	SELECT a.tipo INTO v_almacen_tipo
	FROM public.almacenes a
	WHERE a.id = v_almacen AND a.activo;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El almacén elegido no existe o está inactivo.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	-- La tasa es del día de la venta en hora de Venezuela. Si no existe, la
	-- venta sigue adelante y queda sin equivalente en bolívares.
	IF medio IN ('tarjeta', 'transferencia', 'movil') THEN
		SELECT t.tasa INTO v_tasa_venta
		FROM public.tasas_venta t
		WHERE t.fecha = (now() AT TIME ZONE 'America/Caracas')::date;
	END IF;

	INSERT INTO public.ventas (
		usuario_id, usuario_email, medio_pago, total, almacen_id,
		cliente_nombre, cliente_cedula, tasa_venta, total_ves
	)
	VALUES (
		v_usuario, v_email, medio, 0, v_almacen,
		nullif(btrim(cliente_nombre), ''), nullif(btrim(cliente_cedula), ''),
		v_tasa_venta, NULL
	)
	RETURNING id INTO v_venta_id;

	FOR v_item IN SELECT * FROM jsonb_array_elements(items)
	LOOP
		IF jsonb_typeof(v_item->'cantidad') <> 'number' THEN
			RAISE EXCEPTION 'La cantidad de un producto no es válida.';
		END IF;

		v_cantidad := (v_item->>'cantidad')::integer;

		IF v_cantidad IS NULL OR v_cantidad <= 0 THEN
			RAISE EXCEPTION 'La cantidad de un producto debe ser mayor a 0.';
		END IF;

		v_producto_id := (v_item->>'producto_id')::uuid;

		-- Bloquea la fila hasta el final de la transacción: dos ventas
		-- simultáneas del mismo producto no pueden dejar stock negativo.
		SELECT p.nombre, p.precio, p.stock, p.unidades_por_bulto, p.unidades_por_caja
		INTO v_nombre, v_precio, v_stock, v_unidades_por_bulto, v_unidades_por_caja
		FROM public.productos p
		WHERE p.id = v_producto_id
		FOR UPDATE;

		IF NOT FOUND THEN
			RAISE EXCEPTION 'Uno de los productos de la venta ya no existe.';
		END IF;

		-- Si el ítem trae un precio al mayor, se usan sus unidades y su precio
		-- (que ya es el total de la presentación). Si no, se usa la
		-- presentación normal del producto.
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

		INSERT INTO public.venta_items
			(venta_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades, precio_mayor_id)
		VALUES
			(v_venta_id, v_producto_id, v_nombre, v_cantidad, v_precio_presentacion, v_presentacion, v_factor, v_precio_mayor_id);

		v_total := v_total + (v_precio_presentacion * v_cantidad);
	END LOOP;

	-- Total en bolívares = total en pesos / tasa de ventas (COP por bolívar).
	IF v_tasa_venta IS NOT NULL AND v_tasa_venta > 0 THEN
		v_total_ves := round(v_total / v_tasa_venta, 2);
	END IF;

	UPDATE public.ventas
	SET total = v_total, tasa_venta = v_tasa_venta, total_ves = v_total_ves
	WHERE id = v_venta_id;

	RETURN jsonb_build_object(
		'venta_id', v_venta_id,
		'total', v_total,
		'tasa_venta', v_tasa_venta,
		'total_ves', v_total_ves
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.registrar_venta(jsonb, text, uuid, text, text) TO authenticated;
