-- ============================================================================
-- Medios de pago adicionales para Ventas
--
-- La app ofrece Efectivo, Tarjeta, Transferencia, Pago móvil (movil),
-- Nequi y Bancolombia. La tabla ventas y la función registrar_venta tenían
-- un CHECK que solo aceptaba los tres medios originales, así que había que
-- ampliarlo para que los nuevos se puedan guardar.
--
-- Ejecutar en el SQL Editor de Supabase. Se puede volver a correr: solo
-- reemplaza la restricción y la función, no toca datos existentes.
-- ============================================================================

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

DROP FUNCTION IF EXISTS public.registrar_venta(jsonb, text);
DROP FUNCTION IF EXISTS public.registrar_venta(jsonb, text, uuid);

CREATE OR REPLACE FUNCTION public.registrar_venta(
	items jsonb,
	medio text,
	almacen uuid DEFAULT NULL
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

	INSERT INTO public.ventas (usuario_id, usuario_email, medio_pago, total, almacen_id)
	VALUES (v_usuario, v_email, medio, 0, v_almacen)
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

	UPDATE public.ventas SET total = v_total WHERE id = v_venta_id;

	RETURN jsonb_build_object('venta_id', v_venta_id, 'total', v_total);
END;
$$;

GRANT EXECUTE ON FUNCTION public.registrar_venta(jsonb, text, uuid) TO authenticated;
