-- ============================================================================
-- Correcciones de seguridad, validación, roles y ventas — Bodegón Mi Fortaleza
--
-- Ejecutar en: Supabase Dashboard → SQL Editor → New query → pegar todo → Run
-- Es idempotente: se puede ejecutar más de una vez sin romper nada.
--
-- Qué hace:
--   1. Limpia los nombres guardados con espacios extra (p. ej. "harina juana ")
--   2. Agrega validación en la base (precio y stock no negativos)
--   3. RLS en productos: lectura para usuarios AUTENTICADOS y escritura
--      (alta, edición, borrado y stock) solo para administradores
--   4. Tabla `perfiles` con el rol de cada usuario ('caja' o 'administrador'),
--      tomado del rol que la persona elige al registrarse en la app
--   5. Ajusta la autenticación: registro habilitado y sin confirmación por
--      email, para que la cuenta quede usable apenas se crea
--   6. Función `es_administrador()` y permisos de administración de perfiles
--   7. Tablas `ventas` y `venta_items` + RPC `registrar_venta` (atómica, con
--      control y descuento de stock)
--   8. RPC `resumen_ventas` para los cortes de caja y reportes
--   9. RPC `eliminar_usuario` para que un administrador borre cuentas sin
--      necesitar la service_role key
--  10. Cierre de caja: tabla `cierres_caja`, ventas compartidas y RPC
--      `cerrar_caja` (cierra el período y arranca de cero)
--  11. Stock por presentaciones: factores de unidades por bulto y por caja,
--      y venta por unidad, bulto o caja descontando las unidades equivalentes
--  12. Multialmacenes: sede principal y puestos ambulantes, existencias por
--      almacén, ventas por almacén y RPC `transferir_stock` para salidas y
--      devoluciones de sobrantes
--  13. Cierres automáticos: cierre semanal (sábados 18:00) y mensual (último
--      día del mes 23:59) generados con pg_cron a partir de los cierres diarios
--  14. Stock mínimo por producto y alertas de stock bajo en la app
--  15. Límite de 100 bultos por operación (alta, edición y reposición)
--
-- ⚠️ SIN ESTE SCRIPT EJECUTADO:
--    - el rol no queda asignado en la base (todos quedan como 'caja' para RLS)
--    - las páginas /ventas, /reportes y /usuarios no pueden funcionar
-- ============================================================================

-- 1) Normaliza nombres con espacios al inicio/fin
UPDATE productos
SET nombre = btrim(nombre)
WHERE nombre IS DISTINCT FROM btrim(nombre);

-- 2) Validación a nivel base de datos
ALTER TABLE productos DROP CONSTRAINT IF EXISTS productos_precio_check;
ALTER TABLE productos
	ADD CONSTRAINT productos_precio_check CHECK (precio >= 0);

ALTER TABLE productos DROP CONSTRAINT IF EXISTS productos_stock_check;
ALTER TABLE productos
	ADD CONSTRAINT productos_stock_check CHECK (stock >= 0);

-- Factores de presentación: el stock siempre se guarda en unidades y estos
-- valores indican cuántas unidades descuenta vender un bulto o una caja.
ALTER TABLE productos
	ADD COLUMN IF NOT EXISTS unidades_por_bulto integer NOT NULL DEFAULT 1;
ALTER TABLE productos
	ADD COLUMN IF NOT EXISTS unidades_por_caja integer NOT NULL DEFAULT 1;

ALTER TABLE productos DROP CONSTRAINT IF EXISTS productos_unidades_por_bulto_check;
ALTER TABLE productos
	ADD CONSTRAINT productos_unidades_por_bulto_check CHECK (unidades_por_bulto >= 1);

ALTER TABLE productos DROP CONSTRAINT IF EXISTS productos_unidades_por_caja_check;
ALTER TABLE productos
	ADD CONSTRAINT productos_unidades_por_caja_check CHECK (unidades_por_caja >= 1);

-- 3) Row Level Security sobre productos
ALTER TABLE productos ENABLE ROW LEVEL SECURITY;

-- Elimina cualquier política anterior sobre la tabla (sean cuales sean)
DO $$
DECLARE
	pol RECORD;
BEGIN
	FOR pol IN
		SELECT policyname
		FROM pg_policies
		WHERE schemaname = 'public' AND tablename = 'productos'
	LOOP
		EXECUTE format('DROP POLICY %I ON productos', pol.policyname);
	END LOOP;
END $$;

-- Lectura del catálogo para usuarios con sesión iniciada
CREATE POLICY "productos_lectura_autenticada" ON productos
	FOR SELECT TO authenticated
	USING (true);

-- ============================================================================
-- 4) Roles de usuario: caja y administrador
-- ============================================================================

CREATE TABLE IF NOT EXISTS perfiles (
	id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
	email text,
	rol text NOT NULL DEFAULT 'caja' CHECK (rol IN ('caja', 'administrador')),
	creado_en timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE perfiles ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "perfiles_lectura_propia" ON perfiles;
CREATE POLICY "perfiles_lectura_propia" ON perfiles
	FOR SELECT TO authenticated
	USING (auth.uid() = id);

-- El rol elegido en /registro viaja en user_metadata; el trigger lo valida y
-- lo copia a perfiles al crear la cuenta (si falta o no es válido: 'caja')
CREATE OR REPLACE FUNCTION public.crear_perfil_usuario()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	rol_elegido text := lower(NEW.raw_user_meta_data->>'rol');
BEGIN
	IF rol_elegido IS DISTINCT FROM 'caja' AND rol_elegido IS DISTINCT FROM 'administrador' THEN
		rol_elegido := 'caja';
	END IF;

	INSERT INTO public.perfiles (id, email, rol)
	VALUES (NEW.id, NEW.email, rol_elegido)
	ON CONFLICT (id) DO NOTHING;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
	AFTER INSERT ON auth.users
	FOR EACH ROW EXECUTE FUNCTION public.crear_perfil_usuario();

-- Crea perfiles para usuarios ya existentes (por si se crearon antes de este
-- script), conservando el rol que eligieron al registrarse si quedó guardado
INSERT INTO perfiles (id, email, rol)
SELECT
	u.id,
	u.email,
	CASE lower(u.raw_user_meta_data->>'rol')
		WHEN 'administrador' THEN 'administrador'
		ELSE 'caja'
	END
FROM auth.users u
WHERE NOT EXISTS (SELECT 1 FROM perfiles p WHERE p.id = u.id);

-- ============================================================================
-- 5) Configuración de autenticación
--
-- La página /registro usa el registro público de Supabase (la misma clave
-- segura que viaja al navegador), así que el registro tiene que quedar
-- HABILITADO. Además se desactiva la confirmación por email para que la
-- cuenta quede usable apenas se crea.
-- Si el SQL no puede cambiar algo, aparece un aviso (NOTICE) y el mismo
-- cambio se puede hacer a mano desde el dashboard:
--   Authentication → Sign In / Up → "Allow new users to sign up"
--   Authentication → Sign In / Up → Email → "Confirm email"
-- ============================================================================

-- 5a) Registro público habilitado
DO $$
BEGIN
	BEGIN
		UPDATE auth.config SET enable_signup = true;
		RAISE NOTICE 'Registro habilitado (auth.config.enable_signup).';
	EXCEPTION WHEN OTHERS THEN
		RAISE NOTICE 'No se pudo habilitar el registro por SQL: verificá "Allow new users to sign up" en Authentication → Sign In / Up.';
	END;
END $$;

-- 5b) Sin confirmación de email (login inmediato tras crear la cuenta)
DO $$
BEGIN
	BEGIN
		UPDATE auth.config SET enable_confirmations = false;
		RAISE NOTICE 'Confirmación de email desactivada (auth.config.enable_confirmations).';
	EXCEPTION WHEN OTHERS THEN
		BEGIN
			UPDATE auth.config SET mailer_autoconfirm = true;
			RAISE NOTICE 'Confirmación de email desactivada (auth.config.mailer_autoconfirm).';
		EXCEPTION WHEN OTHERS THEN
			BEGIN
				UPDATE auth.settings SET mailer_autoconfirm = true;
				RAISE NOTICE 'Confirmación de email desactivada (auth.settings.mailer_autoconfirm).';
			EXCEPTION WHEN OTHERS THEN
				RAISE NOTICE 'No se pudo desactivar la confirmación por SQL: desactivá "Confirm email" en Authentication → Sign In / Up.';
			END;
		END;
	END;
END $$;

-- ============================================================================
-- 6) Permisos de administrador
-- ============================================================================

-- SECURITY DEFINER: consulta `perfiles` sin volver a disparar sus políticas
-- RLS (evita recursión y permite usar la función dentro de otras políticas).
CREATE OR REPLACE FUNCTION public.es_administrador()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
	SELECT EXISTS (
		SELECT 1
		FROM public.perfiles p
		WHERE p.id = auth.uid() AND p.rol = 'administrador'
	);
$$;

GRANT EXECUTE ON FUNCTION public.es_administrador() TO authenticated;

-- Escritura de productos solo para administradores (SELECT sigue permitido
-- a cualquier usuario autenticado por la política del punto 3)
DROP POLICY IF EXISTS "productos_admin_escritura" ON productos;
CREATE POLICY "productos_admin_escritura" ON productos
	FOR ALL TO authenticated
	USING (public.es_administrador())
	WITH CHECK (public.es_administrador());

-- Los administradores ven y editan todos los perfiles
DROP POLICY IF EXISTS "perfiles_lectura_admin" ON perfiles;
CREATE POLICY "perfiles_lectura_admin" ON perfiles
	FOR SELECT TO authenticated
	USING (public.es_administrador());

DROP POLICY IF EXISTS "perfiles_admin_actualiza" ON perfiles;
CREATE POLICY "perfiles_admin_actualiza" ON perfiles
	FOR UPDATE TO authenticated
	USING (public.es_administrador())
	WITH CHECK (public.es_administrador());

-- Nunca puede quedar el sistema sin administradores (evita quedar bloqueado)
CREATE OR REPLACE FUNCTION public.proteger_ultimo_administrador()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
	IF OLD.rol = 'administrador' AND NEW.rol IS DISTINCT FROM 'administrador' THEN
		IF (SELECT count(*) FROM public.perfiles WHERE rol = 'administrador') <= 1 THEN
			RAISE EXCEPTION 'Tiene que quedar al menos un administrador.';
		END IF;
	END IF;
	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS perfiles_proteger_ultimo_admin ON perfiles;
CREATE TRIGGER perfiles_proteger_ultimo_admin
	BEFORE UPDATE ON perfiles
	FOR EACH ROW EXECUTE FUNCTION public.proteger_ultimo_administrador();

-- ============================================================================
-- 7) Ventas y detalle de ventas
-- ============================================================================

-- Compatibilidad: si ya existe una tabla `ventas` de otro intento (por ejemplo
-- creada a mano con solo id y total), `CREATE TABLE IF NOT EXISTS` la dejaría
-- como está y el resto del script fallaría al buscar columnas que no existen.
-- En ese caso se conserva renombrada (no se borra nada) y se crea la correcta.
DO $$
DECLARE
	sufijo text := to_char(now(), 'YYYYMMDD_HH24MISS');
	nombre text;
	elemento record;
BEGIN
	IF to_regclass('public.ventas') IS NOT NULL
		AND NOT EXISTS (
			SELECT 1 FROM information_schema.columns
			WHERE table_schema = 'public'
				AND table_name = 'ventas'
				AND column_name = 'medio_pago'
		)
	THEN
		nombre := 'ventas_anterior_' || sufijo;
		EXECUTE format('ALTER TABLE public.ventas RENAME TO %I', nombre);
		RAISE NOTICE 'La tabla ventas existente no tenía las columnas de la app. Se guardó como %.', nombre;

		-- Al renombrar una tabla, sus índices y secuencias conservan el nombre
		-- original (ventas_pkey, ventas_id_seq…) y chocarían con los de la
		-- tabla nueva. Se renombran también para poder crearla.
		FOR elemento IN
			SELECT indexname AS viejo
			FROM pg_indexes
			WHERE schemaname = 'public' AND tablename = nombre
		LOOP
			EXECUTE format('ALTER INDEX public.%I RENAME TO %I', elemento.viejo, nombre || '_' || elemento.viejo);
		END LOOP;

		FOR elemento IN
			SELECT c.relname AS viejo
			FROM pg_class c
			JOIN pg_depend d ON d.objid = c.oid AND d.deptype IN ('a', 'i')
			JOIN pg_class t ON t.oid = d.refobjid
			JOIN pg_namespace n ON n.oid = t.relnamespace
			WHERE c.relkind = 'S' AND t.relname = nombre AND n.nspname = 'public'
		LOOP
			EXECUTE format('ALTER SEQUENCE public.%I RENAME TO %I', elemento.viejo, nombre || '_' || elemento.viejo);
		END LOOP;

		IF to_regclass('public.venta_items') IS NOT NULL THEN
			nombre := 'venta_items_anterior_' || sufijo;
			EXECUTE format('ALTER TABLE public.venta_items RENAME TO %I', nombre);
			RAISE NOTICE 'La tabla venta_items existente se guardó como %.', nombre;

			FOR elemento IN
				SELECT indexname AS viejo
				FROM pg_indexes
				WHERE schemaname = 'public' AND tablename = nombre
			LOOP
				EXECUTE format('ALTER INDEX public.%I RENAME TO %I', elemento.viejo, nombre || '_' || elemento.viejo);
			END LOOP;

			FOR elemento IN
				SELECT c.relname AS viejo
				FROM pg_class c
				JOIN pg_depend d ON d.objid = c.oid AND d.deptype IN ('a', 'i')
				JOIN pg_class t ON t.oid = d.refobjid
				JOIN pg_namespace n ON n.oid = t.relnamespace
				WHERE c.relkind = 'S' AND t.relname = nombre AND n.nspname = 'public'
			LOOP
				EXECUTE format('ALTER SEQUENCE public.%I RENAME TO %I', elemento.viejo, nombre || '_' || elemento.viejo);
			END LOOP;
		END IF;
	END IF;
END $$;

CREATE TABLE IF NOT EXISTS ventas (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	medio_pago text NOT NULL CHECK (medio_pago IN ('efectivo', 'tarjeta', 'transferencia')),
	total numeric(12, 2) NOT NULL DEFAULT 0 CHECK (total >= 0)
);

CREATE TABLE IF NOT EXISTS venta_items (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	venta_id bigint NOT NULL REFERENCES ventas (id) ON DELETE CASCADE,
	producto_id uuid REFERENCES productos (id) ON DELETE SET NULL,
	nombre text NOT NULL,
	cantidad integer NOT NULL CHECK (cantidad > 0),
	precio_unitario numeric(12, 2) NOT NULL CHECK (precio_unitario >= 0),
	presentacion text NOT NULL DEFAULT 'unidad'
		CHECK (presentacion IN ('unidad', 'bulto', 'caja')),
	unidades integer NOT NULL DEFAULT 1 CHECK (unidades > 0)
);

-- Compatibilidad con instalaciones anteriores: agrega las columnas nuevas.
ALTER TABLE venta_items
	ADD COLUMN IF NOT EXISTS presentacion text NOT NULL DEFAULT 'unidad';
ALTER TABLE venta_items
	ADD COLUMN IF NOT EXISTS unidades integer NOT NULL DEFAULT 1;

ALTER TABLE venta_items DROP CONSTRAINT IF EXISTS venta_items_presentacion_check;
ALTER TABLE venta_items
	ADD CONSTRAINT venta_items_presentacion_check
	CHECK (presentacion IN ('unidad', 'bulto', 'caja'));

ALTER TABLE venta_items DROP CONSTRAINT IF EXISTS venta_items_unidades_check;
ALTER TABLE venta_items
	ADD CONSTRAINT venta_items_unidades_check CHECK (unidades > 0);

CREATE INDEX IF NOT EXISTS ventas_fecha_idx ON ventas (fecha DESC);
CREATE INDEX IF NOT EXISTS venta_items_venta_id_idx ON venta_items (venta_id);

ALTER TABLE ventas ENABLE ROW LEVEL SECURITY;
ALTER TABLE venta_items ENABLE ROW LEVEL SECURITY;

-- Cada usuario ve sus propias ventas; los administradores ven todas.
DROP POLICY IF EXISTS "ventas_lectura" ON ventas;
CREATE POLICY "ventas_lectura" ON ventas
	FOR SELECT TO authenticated
	USING (usuario_id = auth.uid() OR public.es_administrador());

-- El detalle se ve si se ve la venta a la que pertenece.
DROP POLICY IF EXISTS "venta_items_lectura" ON venta_items;
CREATE POLICY "venta_items_lectura" ON venta_items
	FOR SELECT TO authenticated
	USING (
		EXISTS (
			SELECT 1
			FROM public.ventas v
			WHERE v.id = venta_items.venta_id
		)
	);

-- No hay políticas de INSERT/UPDATE/DELETE sobre ventas: las altas se hacen
-- únicamente con la función `registrar_venta`, que valida y descuenta stock
-- de forma atómica (todo o nada).
CREATE OR REPLACE FUNCTION public.registrar_venta(items jsonb, medio text)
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
	v_total numeric(12, 2) := 0;
	v_venta_id bigint;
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

	IF medio IS NULL OR medio NOT IN ('efectivo', 'tarjeta', 'transferencia') THEN
		RAISE EXCEPTION 'Elegí un medio de pago válido.';
	END IF;

	IF items IS NULL OR jsonb_typeof(items) <> 'array' OR jsonb_array_length(items) = 0 THEN
		RAISE EXCEPTION 'La venta no tiene productos.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.ventas (usuario_id, usuario_email, medio_pago, total)
	VALUES (v_usuario, v_email, medio, 0)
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

		-- Presentación vendida: unidad (1), bulto o caja (factor del producto).
		v_presentacion := coalesce(v_item->>'presentacion', 'unidad');
		IF v_presentacion NOT IN ('unidad', 'bulto', 'caja') THEN
			RAISE EXCEPTION 'La presentación de un producto no es válida.';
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

		v_factor := CASE v_presentacion
			WHEN 'bulto' THEN greatest(coalesce(v_unidades_por_bulto, 1), 1)
			WHEN 'caja' THEN greatest(coalesce(v_unidades_por_caja, 1), 1)
			ELSE 1
		END;

		v_unidades := v_cantidad * v_factor;
		v_precio_presentacion := v_precio * v_factor;

		IF v_stock < v_unidades THEN
			RAISE EXCEPTION 'No hay stock suficiente de «%» (disponible: % unidades).', v_nombre, v_stock;
		END IF;

		UPDATE public.productos
		SET stock = stock - v_unidades
		WHERE id = v_producto_id;

		INSERT INTO public.venta_items
			(venta_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades)
		VALUES
			(v_venta_id, v_producto_id, v_nombre, v_cantidad, v_precio_presentacion, v_presentacion, v_factor);

		v_total := v_total + (v_precio_presentacion * v_cantidad);
	END LOOP;

	UPDATE public.ventas SET total = v_total WHERE id = v_venta_id;

	RETURN jsonb_build_object('venta_id', v_venta_id, 'total', v_total);
END;
$$;

GRANT EXECUTE ON FUNCTION public.registrar_venta(jsonb, text) TO authenticated;

-- ============================================================================
-- 8) Resumen para cortes de caja y reportes
--
-- Devuelve una fila por medio de pago con la cantidad de ventas y el total.
-- Es SECURITY INVOKER: respeta RLS (un administrador ve todo; un usuario de
-- caja solo sus propias ventas).
-- ============================================================================

CREATE OR REPLACE FUNCTION public.resumen_ventas(desde timestamptz, hasta timestamptz)
RETURNS TABLE (medio_pago text, cantidad bigint, total numeric)
LANGUAGE sql
STABLE
SET search_path = public
AS $$
	SELECT v.medio_pago, count(*) AS cantidad, coalesce(sum(v.total), 0) AS total
	FROM public.ventas v
	WHERE v.fecha >= desde AND v.fecha < hasta
	GROUP BY v.medio_pago
	ORDER BY v.medio_pago;
$$;

GRANT EXECUTE ON FUNCTION public.resumen_ventas(timestamptz, timestamptz) TO authenticated;

-- ============================================================================
-- 9) Eliminar cuentas (solo administradores)
--
-- Se hace con una función SECURITY DEFINER para no necesitar la service_role
-- key en la app: la función comprueba que quien llama sea administrador y
-- borra el usuario de auth.users. Al borrarlo se elimina su perfil
-- (FK ON DELETE CASCADE) y sus ventas se conservan (usuario_id pasa a NULL;
-- queda guardado el email en cada comprobante).
-- ============================================================================

CREATE OR REPLACE FUNCTION public.eliminar_usuario(usuario_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_rol text;
BEGIN
	IF auth.uid() IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión.';
	END IF;

	IF NOT public.es_administrador() THEN
		RAISE EXCEPTION 'Solo un administrador puede eliminar cuentas.';
	END IF;

	IF usuario_id IS NULL THEN
		RAISE EXCEPTION 'No se indicó qué cuenta eliminar.';
	END IF;

	IF usuario_id = auth.uid() THEN
		RAISE EXCEPTION 'No podés eliminar tu propia cuenta.';
	END IF;

	SELECT p.rol INTO v_rol
	FROM public.perfiles p
	WHERE p.id = usuario_id;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'La cuenta no existe.';
	END IF;

	IF v_rol = 'administrador'
		AND (SELECT count(*) FROM public.perfiles WHERE rol = 'administrador') <= 1 THEN
		RAISE EXCEPTION 'Tiene que quedar al menos un administrador.';
	END IF;

	DELETE FROM auth.users WHERE id = usuario_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.eliminar_usuario(uuid) TO authenticated;

-- ============================================================================
-- 10) Cierre de caja
--
-- El local usa una sola caja: todos los usuarios con sesión ven las ventas del
-- local y cualquiera puede cerrar la caja. Al cerrar se guarda un resumen
-- (fecha, quién cerró, totales y desglose por medio de pago) y las ventas
-- quedan marcadas con ese cierre, así el período siguiente arranca en cero.
-- ============================================================================

-- La caja es compartida: se ven todas las ventas del local, no solo las propias.
DROP POLICY IF EXISTS "ventas_lectura" ON ventas;
CREATE POLICY "ventas_lectura" ON ventas
	FOR SELECT TO authenticated
	USING (true);

CREATE TABLE IF NOT EXISTS cierres_caja (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	desde timestamptz,
	hasta timestamptz NOT NULL DEFAULT now(),
	cantidad integer NOT NULL DEFAULT 0,
	total numeric(12, 2) NOT NULL DEFAULT 0,
	conversiones numeric(12, 2) NOT NULL DEFAULT 0,
	detalle jsonb NOT NULL DEFAULT '[]'::jsonb
);

ALTER TABLE ventas
	ADD COLUMN IF NOT EXISTS cierre_id bigint REFERENCES cierres_caja (id) ON DELETE SET NULL;

-- Agregado en la entrega de cambio de moneda: si no existía, la columna nueva
-- queda en 0 y no altera los cierres anteriores.
ALTER TABLE cierres_caja
	ADD COLUMN IF NOT EXISTS conversiones numeric(12, 2) NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS ventas_cierre_id_idx ON ventas (cierre_id);
CREATE INDEX IF NOT EXISTS cierres_caja_fecha_idx ON cierres_caja (fecha DESC);

ALTER TABLE cierres_caja ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "cierres_lectura" ON cierres_caja;
CREATE POLICY "cierres_lectura" ON cierres_caja
	FOR SELECT TO authenticated
	USING (true);

-- Cierre automático: calcula las ventas todavía abiertas (sin cierre), guarda
-- el resumen y las marca como cerradas. Todo o nada.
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
	v_desde timestamptz;
	v_hasta timestamptz := now();
	v_detalle jsonb;
	v_cierre_id bigint;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para cerrar la caja.';
	END IF;

	-- Solo el rol de caja cierra; el administrador únicamente consulta.
	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol = 'caja'
	) THEN
		RAISE EXCEPTION 'Solo el rol de caja puede cerrar la caja.';
	END IF;

	-- Evita que dos cierres simultáneos se pisen.
	PERFORM pg_advisory_xact_lock(hashtext('bodegon_cierre_caja'));

	SELECT count(*), coalesce(sum(total), 0), min(fecha)
	INTO v_cantidad, v_total, v_desde
	FROM public.ventas
	WHERE cierre_id IS NULL;

	IF v_cantidad = 0 THEN
		RAISE EXCEPTION 'No hay ventas para cerrar.';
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
		SELECT medio_pago, count(*) AS cantidad, sum(total) AS total
		FROM public.ventas
		WHERE cierre_id IS NULL
		GROUP BY medio_pago
	) AS por_medio;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.cierres_caja
		(usuario_id, usuario_email, desde, hasta, cantidad, total, detalle)
	VALUES
		(v_usuario, v_email, v_desde, v_hasta, v_cantidad, v_total, v_detalle)
	RETURNING id INTO v_cierre_id;

	UPDATE public.ventas SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;

	RETURN jsonb_build_object(
		'id', v_cierre_id,
		'fecha', v_hasta,
		'usuario_email', v_email,
		'desde', v_desde,
		'hasta', v_hasta,
		'cantidad', v_cantidad,
		'total', v_total,
		'detalle', v_detalle
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.cerrar_caja() TO authenticated;

-- ============================================================================
-- 12) Multialmacenes y transferencias
--
-- Tres almacenes:
--   · Bodegón Mi Fortaleza (sede principal): su stock es `productos.stock`.
--   · Puesto del sábado
--   · Puesto del domingo
--
-- El stock de los puestos vive en `existencias` y se controla aparte. Las
-- salidas descuentan de la sede principal y suman al puesto; las devoluciones
-- de sobrantes hacen el camino inverso. Todo se registra en `transferencias`.
-- ============================================================================

CREATE TABLE IF NOT EXISTS almacenes (
	id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
	nombre text NOT NULL UNIQUE,
	tipo text NOT NULL DEFAULT 'puesto' CHECK (tipo IN ('central', 'puesto')),
	dia text CHECK (dia IN ('sabado', 'domingo')),
	activo boolean NOT NULL DEFAULT true,
	creado_en timestamptz NOT NULL DEFAULT now()
);

-- Solo puede existir un almacén central
CREATE UNIQUE INDEX IF NOT EXISTS almacenes_un_central
	ON almacenes (tipo) WHERE tipo = 'central';

-- Nombres oficiales. Los UPDATE normalizan los nombres en instalaciones que
-- se hayan creado con una versión anterior del script.
UPDATE almacenes
SET nombre = 'Bodegón Mi Fortaleza (sede principal)'
WHERE tipo = 'central'
	AND nombre <> 'Bodegón Mi Fortaleza (sede principal)';

UPDATE almacenes
SET nombre = 'Puesto del sábado'
WHERE tipo = 'puesto'
	AND dia = 'sabado'
	AND nombre <> 'Puesto del sábado';

UPDATE almacenes
SET nombre = 'Puesto del domingo'
WHERE tipo = 'puesto'
	AND dia = 'domingo'
	AND nombre <> 'Puesto del domingo';

INSERT INTO almacenes (nombre, tipo, dia)
SELECT 'Bodegón Mi Fortaleza (sede principal)', 'central', NULL
WHERE NOT EXISTS (SELECT 1 FROM almacenes WHERE tipo = 'central');

INSERT INTO almacenes (nombre, tipo, dia)
SELECT 'Puesto del sábado', 'puesto', 'sabado'
WHERE NOT EXISTS (SELECT 1 FROM almacenes WHERE tipo = 'puesto' AND dia = 'sabado')
ON CONFLICT (nombre) DO NOTHING;

INSERT INTO almacenes (nombre, tipo, dia)
SELECT 'Puesto del domingo', 'puesto', 'domingo'
WHERE NOT EXISTS (SELECT 1 FROM almacenes WHERE tipo = 'puesto' AND dia = 'domingo')
ON CONFLICT (nombre) DO NOTHING;

ALTER TABLE almacenes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "almacenes_lectura" ON almacenes;
CREATE POLICY "almacenes_lectura" ON almacenes
	FOR SELECT TO authenticated
	USING (true);

DROP POLICY IF EXISTS "almacenes_admin_escritura" ON almacenes;
CREATE POLICY "almacenes_admin_escritura" ON almacenes
	FOR ALL TO authenticated
	USING (public.es_administrador())
	WITH CHECK (public.es_administrador());

GRANT SELECT ON public.almacenes TO authenticated;

-- Existencias por almacén. La fila del almacén central se mantiene
-- sincronizada con `productos.stock` con el trigger de más abajo.
CREATE TABLE IF NOT EXISTS existencias (
	almacen_id uuid NOT NULL REFERENCES almacenes (id) ON DELETE CASCADE,
	producto_id uuid NOT NULL REFERENCES productos (id) ON DELETE CASCADE,
	stock integer NOT NULL DEFAULT 0 CHECK (stock >= 0),
	actualizado_en timestamptz NOT NULL DEFAULT now(),
	PRIMARY KEY (almacen_id, producto_id)
);

CREATE INDEX IF NOT EXISTS existencias_producto_idx ON existencias (producto_id);

ALTER TABLE existencias ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "existencias_lectura" ON existencias;
CREATE POLICY "existencias_lectura" ON existencias
	FOR SELECT TO authenticated
	USING (true);

DROP POLICY IF EXISTS "existencias_admin_escritura" ON existencias;
CREATE POLICY "existencias_admin_escritura" ON existencias
	FOR ALL TO authenticated
	USING (public.es_administrador())
	WITH CHECK (public.es_administrador());

GRANT SELECT ON public.existencias TO authenticated;

-- Mantiene la existencia central igual a productos.stock. Así las ventas y
-- reposiciones que ya actualizan productos.stock se reflejan en el almacén.
CREATE OR REPLACE FUNCTION public.sincronizar_existencia_central()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_central uuid;
BEGIN
	SELECT a.id INTO v_central
	FROM public.almacenes a
	WHERE a.tipo = 'central'
	LIMIT 1;

	IF v_central IS NULL THEN
		RETURN NEW;
	END IF;

	INSERT INTO public.existencias (almacen_id, producto_id, stock)
	VALUES (v_central, NEW.id, NEW.stock)
	ON CONFLICT (almacen_id, producto_id)
	DO UPDATE SET stock = EXCLUDED.stock, actualizado_en = now();

	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS productos_sincronizar_existencia_central ON productos;
CREATE TRIGGER productos_sincronizar_existencia_central
	AFTER INSERT OR UPDATE OF stock ON productos
	FOR EACH ROW EXECUTE FUNCTION public.sincronizar_existencia_central();

-- Carga inicial: el stock que ya existía queda en la sede principal
INSERT INTO existencias (almacen_id, producto_id, stock)
SELECT a.id, p.id, p.stock
FROM productos p
JOIN almacenes a ON a.tipo = 'central'
ON CONFLICT (almacen_id, producto_id)
DO UPDATE SET stock = EXCLUDED.stock, actualizado_en = now();

-- Cada venta guarda desde qué almacén salió el stock
ALTER TABLE ventas
	ADD COLUMN IF NOT EXISTS almacen_id uuid REFERENCES almacenes (id) ON DELETE SET NULL;

UPDATE ventas v
SET almacen_id = a.id
FROM almacenes a
WHERE a.tipo = 'central' AND v.almacen_id IS NULL;

CREATE INDEX IF NOT EXISTS ventas_almacen_id_idx ON ventas (almacen_id);

-- Venta atómica con almacén: si es la sede principal descuenta productos.stock;
-- si es un puesto, descuenta su fila en existencias.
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

	IF medio IS NULL OR medio NOT IN ('efectivo', 'tarjeta', 'transferencia') THEN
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

		-- Presentación vendida: unidad (1), bulto o caja (factor del producto).
		v_presentacion := coalesce(v_item->>'presentacion', 'unidad');
		IF v_presentacion NOT IN ('unidad', 'bulto', 'caja') THEN
			RAISE EXCEPTION 'La presentación de un producto no es válida.';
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

		v_factor := CASE v_presentacion
			WHEN 'bulto' THEN greatest(coalesce(v_unidades_por_bulto, 1), 1)
			WHEN 'caja' THEN greatest(coalesce(v_unidades_por_caja, 1), 1)
			ELSE 1
		END;

		v_unidades := v_cantidad * v_factor;
		v_precio_presentacion := v_precio * v_factor;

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
			(venta_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades)
		VALUES
			(v_venta_id, v_producto_id, v_nombre, v_cantidad, v_precio_presentacion, v_presentacion, v_factor);

		v_total := v_total + (v_precio_presentacion * v_cantidad);
	END LOOP;

	UPDATE public.ventas SET total = v_total WHERE id = v_venta_id;

	RETURN jsonb_build_object('venta_id', v_venta_id, 'total', v_total);
END;
$$;

GRANT EXECUTE ON FUNCTION public.registrar_venta(jsonb, text, uuid) TO authenticated;

-- ============================================================================
-- Transferencias entre almacenes (salidas y devoluciones)
-- ============================================================================

CREATE TABLE IF NOT EXISTS transferencias (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	origen_id uuid REFERENCES almacenes (id) ON DELETE SET NULL,
	destino_id uuid REFERENCES almacenes (id) ON DELETE SET NULL,
	tipo text NOT NULL DEFAULT 'traslado'
		CHECK (tipo IN ('salida', 'devolucion', 'traslado')),
	nota text,
	total_unidades integer NOT NULL DEFAULT 0 CHECK (total_unidades >= 0)
);

CREATE TABLE IF NOT EXISTS transferencia_items (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	transferencia_id bigint NOT NULL REFERENCES transferencias (id) ON DELETE CASCADE,
	producto_id uuid REFERENCES productos (id) ON DELETE SET NULL,
	nombre text NOT NULL,
	cantidad integer NOT NULL CHECK (cantidad > 0),
	presentacion text NOT NULL DEFAULT 'unidad'
		CHECK (presentacion IN ('unidad', 'bulto', 'caja')),
	unidades integer NOT NULL DEFAULT 1 CHECK (unidades > 0)
);

CREATE INDEX IF NOT EXISTS transferencias_fecha_idx ON transferencias (fecha DESC);
CREATE INDEX IF NOT EXISTS transferencia_items_transferencia_idx
	ON transferencia_items (transferencia_id);

ALTER TABLE transferencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE transferencia_items ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "transferencias_lectura" ON transferencias;
CREATE POLICY "transferencias_lectura" ON transferencias
	FOR SELECT TO authenticated
	USING (true);

DROP POLICY IF EXISTS "transferencia_items_lectura" ON transferencia_items;
CREATE POLICY "transferencia_items_lectura" ON transferencia_items
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.transferencias TO authenticated;
GRANT SELECT ON public.transferencia_items TO authenticated;

-- Mueve stock entre almacenes en una sola transacción:
--   · si el origen es la sede principal, descuenta productos.stock
--   · si el destino es la sede principal, suma productos.stock
--   · para los puestos, usa la tabla existencias
-- El tipo se deduce solo: 'salida' (central → puesto), 'devolucion'
-- (puesto → central) o 'traslado' (puesto → puesto).
CREATE OR REPLACE FUNCTION public.transferir_stock(
	items jsonb,
	origen uuid,
	destino uuid,
	nota text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_central uuid;
	v_origen_tipo text;
	v_destino_tipo text;
	v_tipo text;
	v_item jsonb;
	v_producto_id uuid;
	v_cantidad integer;
	v_presentacion text;
	v_factor integer;
	v_unidades integer;
	v_nombre text;
	v_stock integer;
	v_unidades_por_bulto integer;
	v_unidades_por_caja integer;
	v_total_unidades integer := 0;
	v_transferencia_id bigint;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para mover stock.';
	END IF;

	IF NOT public.es_administrador() THEN
		RAISE EXCEPTION 'Solo un administrador puede mover stock entre almacenes.';
	END IF;

	IF origen IS NULL OR destino IS NULL THEN
		RAISE EXCEPTION 'Elegí el almacén de origen y el de destino.';
	END IF;

	IF origen = destino THEN
		RAISE EXCEPTION 'El almacén de origen y el de destino tienen que ser distintos.';
	END IF;

	SELECT a.tipo INTO v_origen_tipo
	FROM public.almacenes a
	WHERE a.id = origen AND a.activo;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El almacén de origen no existe o está inactivo.';
	END IF;

	SELECT a.tipo INTO v_destino_tipo
	FROM public.almacenes a
	WHERE a.id = destino AND a.activo;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El almacén de destino no existe o está inactivo.';
	END IF;

	IF items IS NULL OR jsonb_typeof(items) <> 'array' OR jsonb_array_length(items) = 0 THEN
		RAISE EXCEPTION 'La transferencia no tiene productos.';
	END IF;

	SELECT a.id INTO v_central
	FROM public.almacenes a
	WHERE a.tipo = 'central'
	LIMIT 1;

	IF v_central IS NULL THEN
		RAISE EXCEPTION 'No hay un almacén principal configurado.';
	END IF;

	v_tipo := CASE
		WHEN origen = v_central THEN 'salida'
		WHEN destino = v_central THEN 'devolucion'
		ELSE 'traslado'
	END;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.transferencias
		(usuario_id, usuario_email, origen_id, destino_id, tipo, nota)
	VALUES
		(v_usuario, v_email, origen, destino, v_tipo, nullif(btrim(coalesce(nota, '')), ''))
	RETURNING id INTO v_transferencia_id;

	FOR v_item IN SELECT * FROM jsonb_array_elements(items)
	LOOP
		IF jsonb_typeof(v_item->'cantidad') <> 'number' THEN
			RAISE EXCEPTION 'La cantidad de un producto no es válida.';
		END IF;

		v_cantidad := (v_item->>'cantidad')::integer;

		IF v_cantidad IS NULL OR v_cantidad <= 0 THEN
			RAISE EXCEPTION 'La cantidad de un producto debe ser mayor a 0.';
		END IF;

		v_presentacion := coalesce(v_item->>'presentacion', 'unidad');
		IF v_presentacion NOT IN ('unidad', 'bulto', 'caja') THEN
			RAISE EXCEPTION 'La presentación de un producto no es válida.';
		END IF;

		v_producto_id := (v_item->>'producto_id')::uuid;

		SELECT p.nombre, p.stock, p.unidades_por_bulto, p.unidades_por_caja
		INTO v_nombre, v_stock, v_unidades_por_bulto, v_unidades_por_caja
		FROM public.productos p
		WHERE p.id = v_producto_id
		FOR UPDATE;

		IF NOT FOUND THEN
			RAISE EXCEPTION 'Uno de los productos de la transferencia ya no existe.';
		END IF;

		v_factor := CASE v_presentacion
			WHEN 'bulto' THEN greatest(coalesce(v_unidades_por_bulto, 1), 1)
			WHEN 'caja' THEN greatest(coalesce(v_unidades_por_caja, 1), 1)
			ELSE 1
		END;

		v_unidades := v_cantidad * v_factor;

		-- Descuenta del origen
		IF origen = v_central THEN
			IF v_stock < v_unidades THEN
				RAISE EXCEPTION 'No hay stock suficiente de «%» en la sede principal (disponible: % unidades).', v_nombre, v_stock;
			END IF;

			UPDATE public.productos
			SET stock = stock - v_unidades
			WHERE id = v_producto_id;
		ELSE
			SELECT e.stock INTO v_stock
			FROM public.existencias e
			WHERE e.almacen_id = origen AND e.producto_id = v_producto_id
			FOR UPDATE;

			IF NOT FOUND THEN
				v_stock := 0;
			END IF;

			IF v_stock < v_unidades THEN
				RAISE EXCEPTION 'No hay stock suficiente de «%» en el almacén de origen (disponible: % unidades).', v_nombre, v_stock;
			END IF;

			UPDATE public.existencias
			SET stock = stock - v_unidades, actualizado_en = now()
			WHERE almacen_id = origen AND producto_id = v_producto_id;
		END IF;

		-- Suma en el destino
		IF destino = v_central THEN
			UPDATE public.productos
			SET stock = stock + v_unidades
			WHERE id = v_producto_id;
		ELSE
			INSERT INTO public.existencias (almacen_id, producto_id, stock)
			VALUES (destino, v_producto_id, v_unidades)
			ON CONFLICT (almacen_id, producto_id)
			DO UPDATE SET
				stock = existencias.stock + EXCLUDED.stock,
				actualizado_en = now();
		END IF;

		INSERT INTO public.transferencia_items
			(transferencia_id, producto_id, nombre, cantidad, presentacion, unidades)
		VALUES
			(v_transferencia_id, v_producto_id, v_nombre, v_cantidad, v_presentacion, v_factor);

		v_total_unidades := v_total_unidades + v_unidades;
	END LOOP;

	UPDATE public.transferencias
	SET total_unidades = v_total_unidades
	WHERE id = v_transferencia_id;

	RETURN jsonb_build_object(
		'transferencia_id', v_transferencia_id,
		'tipo', v_tipo,
		'unidades', v_total_unidades
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.transferir_stock(jsonb, uuid, uuid, text) TO authenticated;

-- ============================================================================
-- 13) Cierres automáticos semanales y mensuales
--
-- Todos los sábados a las 18:00 (hora de Venezuela) se genera un cierre
-- semanal con los cierres diarios del período. El último día de cada mes, a
-- las 23:59, se genera el cierre mensual. Antes de cada cierre automático se
-- cierran las ventas que hayan quedado abiertas, para no perder ninguna.
--
-- Los cierres se guardan en `cierres_periodo` y se ven en Cierre de caja.
-- La programación usa pg_cron. El bloque final intenta activarla y programa
-- los dos trabajos; si no se puede activar desde SQL, se activa en
-- Dashboard → Database → Extensions → pg_cron y se vuelve a ejecutar el bloque.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.cierres_periodo (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	tipo text NOT NULL CHECK (tipo IN ('semanal', 'mensual')),
	desde timestamptz NOT NULL,
	hasta timestamptz NOT NULL,
	cierres integer NOT NULL DEFAULT 0,
	ventas integer NOT NULL DEFAULT 0,
	total numeric(12, 2) NOT NULL DEFAULT 0,
	detalle jsonb NOT NULL DEFAULT '[]'::jsonb,
	creado_en timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS cierres_periodo_tipo_hasta_idx
	ON public.cierres_periodo (tipo, hasta DESC);

ALTER TABLE public.cierres_periodo ENABLE ROW LEVEL SECURITY;

-- Solo el administrador consulta los cierres semanales y mensuales.
DROP POLICY IF EXISTS "cierres_periodo_lectura_admin" ON public.cierres_periodo;
CREATE POLICY "cierres_periodo_lectura_admin" ON public.cierres_periodo
	FOR SELECT TO authenticated
	USING (public.es_administrador());

GRANT SELECT ON public.cierres_periodo TO authenticated;

-- Cierra las ventas que quedaron abiertas y guarda un cierre diario. Es la
-- misma mecánica de `cerrar_caja`, pero sin usuario: la ejecuta el sistema.
CREATE OR REPLACE FUNCTION public.cerrar_caja_automatico()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_cantidad integer;
	v_total numeric(12, 2);
	v_desde timestamptz;
	v_detalle jsonb;
	v_cierre_id bigint;
	v_hasta timestamptz := now();
BEGIN
	SELECT count(*), coalesce(sum(total), 0), min(fecha)
	INTO v_cantidad, v_total, v_desde
	FROM public.ventas
	WHERE cierre_id IS NULL;

	IF v_cantidad = 0 THEN
		RETURN jsonb_build_object('cerrado', false);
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
		SELECT medio_pago, count(*) AS cantidad, sum(total) AS total
		FROM public.ventas
		WHERE cierre_id IS NULL
		GROUP BY medio_pago
	) AS por_medio;

	INSERT INTO public.cierres_caja
		(usuario_id, usuario_email, desde, hasta, cantidad, total, detalle)
	VALUES
		(NULL, 'Sistema (automático)', v_desde, v_hasta, v_cantidad, v_total, v_detalle)
	RETURNING id INTO v_cierre_id;

	UPDATE public.ventas SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;

	RETURN jsonb_build_object(
		'cerrado', true,
		'id', v_cierre_id,
		'cantidad', v_cantidad,
		'total', v_total
	);
END;
$$;

-- Agrupa los cierres diarios del período y guarda el cierre semanal o mensual.
-- El período arranca donde terminó el anterior del mismo tipo; si no hay
-- anterior, arranca al inicio de la semana o del mes en hora de Venezuela.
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
	v_detalle jsonb;
	v_id bigint;
BEGIN
	IF p_tipo NOT IN ('semanal', 'mensual') THEN
		RAISE EXCEPTION 'Tipo de cierre inválido: %.', p_tipo;
	END IF;

	-- Encadena con el cierre anterior del mismo tipo para no dejar huecos.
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

	SELECT count(*), coalesce(sum(cantidad), 0), coalesce(sum(total), 0)
	INTO v_cierres, v_ventas, v_total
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
		(tipo, desde, hasta, cierres, ventas, total, detalle)
	VALUES
		(p_tipo, v_desde, v_hasta, v_cierres, v_ventas, v_total, v_detalle)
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
		'detalle', v_detalle
	);
END;
$$;

-- Cierre semanal: sábados 18:00 (Venezuela). Cierra ventas abiertas y agrupa.
CREATE OR REPLACE FUNCTION public.ejecutar_cierre_semanal()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_cierre jsonb;
	v_periodo jsonb;
BEGIN
	PERFORM pg_advisory_xact_lock(hashtext('bodegon_cierre_periodo'));

	-- Evita duplicados si el trabajo se dispara dos veces seguidas.
	IF EXISTS (
		SELECT 1 FROM public.cierres_periodo
		WHERE tipo = 'semanal' AND hasta > now() - interval '1 hour'
	) THEN
		RETURN jsonb_build_object('creado', false, 'motivo', 'Ya existe un cierre semanal reciente.');
	END IF;

	v_cierre := public.cerrar_caja_automatico();
	v_periodo := public.generar_cierre_periodo('semanal', now());

	RETURN jsonb_build_object('cierre_diario', v_cierre, 'periodo', v_periodo);
END;
$$;

-- Cierre mensual: se ejecuta todos los días a las 23:59 de Venezuela, pero
-- solo hace algo si ese día es el último del mes.
CREATE OR REPLACE FUNCTION public.ejecutar_cierre_mensual()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_hoy date := (now() AT TIME ZONE 'America/Caracas')::date;
	v_cierre jsonb;
	v_periodo jsonb;
BEGIN
	IF date_trunc('month', v_hoy) = date_trunc('month', v_hoy + 1) THEN
		RETURN jsonb_build_object('creado', false, 'motivo', 'No es el último día del mes.');
	END IF;

	PERFORM pg_advisory_xact_lock(hashtext('bodegon_cierre_periodo'));

	IF EXISTS (
		SELECT 1 FROM public.cierres_periodo
		WHERE tipo = 'mensual' AND hasta > now() - interval '1 hour'
	) THEN
		RETURN jsonb_build_object('creado', false, 'motivo', 'Ya existe un cierre mensual reciente.');
	END IF;

	v_cierre := public.cerrar_caja_automatico();
	v_periodo := public.generar_cierre_periodo('mensual', now());

	RETURN jsonb_build_object('cierre_diario', v_cierre, 'periodo', v_periodo);
END;
$$;

-- Estas funciones son internas: solo las ejecuta pg_cron (rol administrador
-- de la base). Ningún cliente puede llamarlas desde la API.
REVOKE ALL ON FUNCTION public.cerrar_caja_automatico() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.generar_cierre_periodo(text, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ejecutar_cierre_semanal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.ejecutar_cierre_mensual() FROM PUBLIC, anon, authenticated;

-- Programación automática con pg_cron (horarios en UTC):
--   · sábados 22:00 UTC = sábados 18:00 en Venezuela
--   · todos los días 03:59 UTC = 23:59 del día anterior en Venezuela
DO $$
BEGIN
	IF NOT EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
		BEGIN
			EXECUTE 'CREATE EXTENSION IF NOT EXISTS pg_cron';
		EXCEPTION WHEN OTHERS THEN
			RAISE NOTICE 'No se pudo activar pg_cron desde SQL: %', SQLERRM;
		END;
	END IF;

	IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
		PERFORM cron.unschedule(jobid)
		FROM cron.job
		WHERE jobname IN ('bodegon-cierre-semanal', 'bodegon-cierre-mensual');

		PERFORM cron.schedule(
			'bodegon-cierre-semanal',
			'0 22 * * 6',
			'SELECT public.ejecutar_cierre_semanal();'
		);

		PERFORM cron.schedule(
			'bodegon-cierre-mensual',
			'59 3 * * *',
			'SELECT public.ejecutar_cierre_mensual();'
		);

		RAISE NOTICE 'Cierres automáticos programados: sábados 18:00 y último día del mes 23:59 (hora de Venezuela).';
	ELSE
		RAISE NOTICE 'pg_cron no está activo. Activalo en Database → Extensions y volvé a ejecutar este bloque.';
	END IF;
END;
$$;

-- ============================================================================
-- 14) Stock mínimo por producto
--
-- Cada producto tiene su propio nivel de alerta. Cuando el stock de la sede
-- principal queda en ese valor o por debajo, la app lo marca como «stock bajo»
-- y el administrador ve el aviso en el encabezado y en el inicio.
-- Los productos que ya existían arrancan con un mínimo de 5 unidades.
-- ============================================================================

ALTER TABLE public.productos
	ADD COLUMN IF NOT EXISTS stock_minimo integer NOT NULL DEFAULT 5;

ALTER TABLE public.productos DROP CONSTRAINT IF EXISTS productos_stock_minimo_check;
ALTER TABLE public.productos
	ADD CONSTRAINT productos_stock_minimo_check CHECK (stock_minimo >= 0);

-- ============================================================================
-- 15) Límite de 100 bultos por operación
--
-- El stock se guarda en unidades, así que el máximo depende del producto:
-- 100 × unidades_por_bulto. Solo aplica a productos que se venden por bulto
-- (unidades_por_bulto > 1). Igual que la app, se controla lo que se agrega en
-- cada operación: crear un producto, editar el stock o reponer bultos.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.validar_limite_bultos()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
	v_maximo integer;
BEGIN
	-- Los productos que no se venden por bulto no tienen este límite.
	IF NEW.unidades_por_bulto IS NULL OR NEW.unidades_por_bulto <= 1 THEN
		RETURN NEW;
	END IF;

	v_maximo := 100 * NEW.unidades_por_bulto;

	IF TG_OP = 'INSERT' THEN
		IF NEW.stock > v_maximo THEN
			RAISE EXCEPTION
				'No podés cargar más de 100 bultos de «%» (máximo % unidades).',
				NEW.nombre, v_maximo;
		END IF;
	ELSIF TG_OP = 'UPDATE' THEN
		-- Solo se controla el aumento: descontar stock por ventas siempre vale.
		IF NEW.stock > OLD.stock AND (NEW.stock - OLD.stock) > v_maximo THEN
			RAISE EXCEPTION
				'No podés agregar más de 100 bultos de «%» en una sola operación (máximo % unidades).',
				NEW.nombre, v_maximo;
		END IF;
	END IF;

	RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS productos_limite_bultos ON public.productos;
CREATE TRIGGER productos_limite_bultos
	BEFORE INSERT OR UPDATE OF stock, unidades_por_bulto ON public.productos
	FOR EACH ROW
	EXECUTE FUNCTION public.validar_limite_bultos();

-- ============================================================================
-- 16) Precios al mayor (bulto, caja y bandeja)
--
-- Cada fila guarda un producto del inventario, la presentación al mayor
-- (bulto, caja o bandeja), cuántas unidades trae y el precio total de esa
-- presentación. Se usan en Ventas y Facturación como una opción aparte, más
-- barata que la unidad. Solo el administrador los carga y los elimina.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.precios_mayor (
	id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
	producto_id uuid NOT NULL REFERENCES public.productos (id) ON DELETE CASCADE,
	presentacion text NOT NULL CHECK (presentacion IN ('bulto', 'caja', 'bandeja')),
	unidades integer NOT NULL CHECK (unidades > 0),
	precio numeric(12, 2) NOT NULL CHECK (precio >= 0),
	creado_en timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS precios_mayor_producto_idx
	ON public.precios_mayor (producto_id);

ALTER TABLE public.precios_mayor ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "precios_mayor_lectura" ON public.precios_mayor;
CREATE POLICY "precios_mayor_lectura" ON public.precios_mayor
	FOR SELECT TO authenticated
	USING (true);

DROP POLICY IF EXISTS "precios_mayor_admin" ON public.precios_mayor;
CREATE POLICY "precios_mayor_admin" ON public.precios_mayor
	FOR ALL TO authenticated
	USING (public.es_administrador())
	WITH CHECK (public.es_administrador());

GRANT SELECT, INSERT, UPDATE, DELETE ON public.precios_mayor TO authenticated;

-- La venta puede guardar cuál precio al mayor se usó y aceptar la
-- presentación «bandeja».
ALTER TABLE public.venta_items
	ADD COLUMN IF NOT EXISTS precio_mayor_id uuid
		REFERENCES public.precios_mayor (id) ON DELETE SET NULL;

ALTER TABLE public.venta_items DROP CONSTRAINT IF EXISTS venta_items_presentacion_check;
ALTER TABLE public.venta_items
	ADD CONSTRAINT venta_items_presentacion_check
	CHECK (presentacion IN ('unidad', 'bulto', 'caja', 'bandeja'));

-- Reemplaza la función de venta para resolver las unidades y el precio desde
-- precios_mayor cuando el ítem trae precio_mayor_id.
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

	IF medio IS NULL OR medio NOT IN ('efectivo', 'tarjeta', 'transferencia') THEN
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

-- ============================================================================
-- 17) Salidas de caja: gastos del local y consumo interno
--
-- La cajera registra dos tipos de salida:
--   · gasto:   un pago o gasto del local (monto de dinero que sale de caja).
--   · consumo: un producto que retira un dueño, familiar o empleado. Descuenta
--              stock del almacén elegido, igual que una venta, pero no suma
--              dinero a la caja.
--
-- Toda salida exige una nota con quién retiró el producto o qué se pagó.
-- Al cerrar la caja, los gastos en efectivo se restan del total de ventas
-- para obtener el neto que queda en caja.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.salidas_caja (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	tipo text NOT NULL CHECK (tipo IN ('gasto', 'consumo')),
	almacen_id uuid REFERENCES public.almacenes (id) ON DELETE SET NULL,
	producto_id uuid REFERENCES public.productos (id) ON DELETE SET NULL,
	nombre_producto text,
	cantidad integer CHECK (cantidad IS NULL OR cantidad > 0),
	presentacion text CHECK (presentacion IS NULL OR presentacion IN ('unidad', 'bulto', 'caja')),
	unidades integer CHECK (unidades IS NULL OR unidades > 0),
	monto numeric(12, 2) NOT NULL DEFAULT 0 CHECK (monto >= 0),
	medio_pago text CHECK (medio_pago IS NULL OR medio_pago IN ('efectivo', 'tarjeta', 'transferencia')),
	nota text NOT NULL CHECK (length(btrim(nota)) > 0),
	cierre_id bigint REFERENCES public.cierres_caja (id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS salidas_caja_fecha_idx ON public.salidas_caja (fecha DESC);
CREATE INDEX IF NOT EXISTS salidas_caja_cierre_idx ON public.salidas_caja (cierre_id);

ALTER TABLE public.salidas_caja ENABLE ROW LEVEL SECURITY;

-- Todos los usuarios con sesión pueden consultar las salidas (el cajero ve el
-- historial y el administrador puede auditarlas). Solo se insertan a través de
-- la función registrar_salida_caja, que valida el rol y el stock.
DROP POLICY IF EXISTS "salidas_caja_lectura" ON public.salidas_caja;
CREATE POLICY "salidas_caja_lectura" ON public.salidas_caja
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.salidas_caja TO authenticated;

-- El cierre guarda cuánto se gastó en efectivo, cuánto se convirtió a
-- bolívares y el neto que queda en caja.
ALTER TABLE public.cierres_caja
	ADD COLUMN IF NOT EXISTS gastos numeric(12, 2) NOT NULL DEFAULT 0;
ALTER TABLE public.cierres_caja
	ADD COLUMN IF NOT EXISTS conversiones numeric(12, 2) NOT NULL DEFAULT 0;
ALTER TABLE public.cierres_caja
	ADD COLUMN IF NOT EXISTS neto numeric(12, 2) NOT NULL DEFAULT 0;

-- Los cierres anteriores no tenían gastos ni conversiones: su neto es igual al
-- total vendido. Los nuevos pueden tener neto 0 legítimamente, por eso se
-- excluyen los que ya registraron conversiones.
UPDATE public.cierres_caja
SET neto = total
WHERE neto = 0 AND total > 0 AND gastos = 0 AND conversiones = 0;

ALTER TABLE public.cierres_periodo
	ADD COLUMN IF NOT EXISTS gastos numeric(12, 2) NOT NULL DEFAULT 0;
ALTER TABLE public.cierres_periodo
	ADD COLUMN IF NOT EXISTS conversiones numeric(12, 2) NOT NULL DEFAULT 0;
ALTER TABLE public.cierres_periodo
	ADD COLUMN IF NOT EXISTS neto numeric(12, 2) NOT NULL DEFAULT 0;

UPDATE public.cierres_periodo
SET neto = total
WHERE neto = 0 AND total > 0 AND gastos = 0 AND conversiones = 0;

-- Registra una salida de caja en una sola transacción. Para consumo interno
-- bloquea el producto y descuenta las unidades del almacén elegido.
CREATE OR REPLACE FUNCTION public.registrar_salida_caja(
	p_tipo text,
	p_nota text,
	p_monto numeric DEFAULT 0,
	p_medio text DEFAULT 'efectivo',
	p_almacen uuid DEFAULT NULL,
	p_producto uuid DEFAULT NULL,
	p_cantidad integer DEFAULT NULL,
	p_presentacion text DEFAULT 'unidad'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_central uuid;
	v_almacen uuid;
	v_nombre text;
	v_precio numeric(12, 2);
	v_stock integer;
	v_factor integer;
	v_unidades integer;
	v_unidades_por_bulto integer;
	v_unidades_por_caja integer;
	v_monto numeric(12, 2);
	v_salida_id bigint;
	v_fecha timestamptz;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para registrar una salida de caja.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol = 'caja'
	) THEN
		RAISE EXCEPTION 'Solo el rol de caja puede registrar salidas de caja.';
	END IF;

	IF p_tipo IS NULL OR p_tipo NOT IN ('gasto', 'consumo') THEN
		RAISE EXCEPTION 'Elegí si es un gasto del local o un consumo interno.';
	END IF;

	IF p_nota IS NULL OR length(btrim(p_nota)) = 0 THEN
		RAISE EXCEPTION 'Escribí una nota: quién retiró el producto o qué pago o gasto se hizo.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	-- Gasto o pago del local: solo registra el dinero que sale de caja.
	IF p_tipo = 'gasto' THEN
		IF p_monto IS NULL OR p_monto <= 0 THEN
			RAISE EXCEPTION 'El monto del gasto debe ser mayor a 0.';
		END IF;

		IF p_medio IS NULL OR p_medio NOT IN ('efectivo', 'tarjeta', 'transferencia') THEN
			RAISE EXCEPTION 'Elegí un medio de pago válido.';
		END IF;

		INSERT INTO public.salidas_caja
			(usuario_id, usuario_email, tipo, monto, medio_pago, nota)
		VALUES
			(v_usuario, v_email, 'gasto', p_monto, p_medio, btrim(p_nota))
		RETURNING id, fecha INTO v_salida_id, v_fecha;

		RETURN jsonb_build_object(
			'id', v_salida_id,
			'fecha', v_fecha,
			'tipo', 'gasto',
			'monto', p_monto,
			'medio_pago', p_medio,
			'nota', btrim(p_nota)
		);
	END IF;

	-- Consumo interno: valida el producto y descuenta stock.
	IF p_producto IS NULL THEN
		RAISE EXCEPTION 'Elegí el producto que se retiró.';
	END IF;
	IF p_cantidad IS NULL OR p_cantidad <= 0 THEN
		RAISE EXCEPTION 'La cantidad debe ser mayor a 0.';
	END IF;
	IF p_presentacion IS NULL OR p_presentacion NOT IN ('unidad', 'bulto', 'caja') THEN
		RAISE EXCEPTION 'Elegí una presentación válida.';
	END IF;

	SELECT a.id INTO v_central
	FROM public.almacenes a
	WHERE a.tipo = 'central'
	LIMIT 1;

	IF v_central IS NULL THEN
		RAISE EXCEPTION 'No hay un almacén principal configurado.';
	END IF;

	v_almacen := coalesce(p_almacen, v_central);

	IF NOT EXISTS (
		SELECT 1 FROM public.almacenes a
		WHERE a.id = v_almacen AND a.activo
	) THEN
		RAISE EXCEPTION 'El almacén elegido no existe o está inactivo.';
	END IF;

	-- Bloquea el producto hasta el final de la transacción para no dejar stock
	-- negativo si dos consumos o ventas coinciden.
	SELECT p.nombre, p.precio, p.stock, p.unidades_por_bulto, p.unidades_por_caja
	INTO v_nombre, v_precio, v_stock, v_unidades_por_bulto, v_unidades_por_caja
	FROM public.productos p
	WHERE p.id = p_producto
	FOR UPDATE;

	IF NOT FOUND THEN
		RAISE EXCEPTION 'El producto elegido ya no existe.';
	END IF;

	v_factor := CASE p_presentacion
		WHEN 'bulto' THEN greatest(coalesce(v_unidades_por_bulto, 1), 1)
		WHEN 'caja' THEN greatest(coalesce(v_unidades_por_caja, 1), 1)
		ELSE 1
	END;

	v_unidades := p_cantidad * v_factor;

	IF v_almacen = v_central THEN
		IF v_stock < v_unidades THEN
			RAISE EXCEPTION 'No hay stock suficiente de «%» en la sede principal (disponible: % unidades).', v_nombre, v_stock;
		END IF;

		UPDATE public.productos
		SET stock = stock - v_unidades
		WHERE id = p_producto;
	ELSE
		SELECT e.stock INTO v_stock
		FROM public.existencias e
		WHERE e.almacen_id = v_almacen AND e.producto_id = p_producto
		FOR UPDATE;

		IF NOT FOUND THEN
			v_stock := 0;
		END IF;

		IF v_stock < v_unidades THEN
			RAISE EXCEPTION 'No hay stock suficiente de «%» en el puesto (disponible: % unidades).', v_nombre, v_stock;
		END IF;

		UPDATE public.existencias
		SET stock = stock - v_unidades, actualizado_en = now()
		WHERE almacen_id = v_almacen AND producto_id = p_producto;
	END IF;

	-- El monto del consumo es solo un valor de referencia (precio de venta);
	-- no se suma ni se resta de la caja.
	v_monto := v_precio * v_unidades;

	INSERT INTO public.salidas_caja
		(usuario_id, usuario_email, tipo, almacen_id, producto_id, nombre_producto,
		 cantidad, presentacion, unidades, monto, nota)
	VALUES
		(v_usuario, v_email, 'consumo', v_almacen, p_producto, v_nombre,
		 p_cantidad, p_presentacion, v_unidades, v_monto, btrim(p_nota))
	RETURNING id, fecha INTO v_salida_id, v_fecha;

	RETURN jsonb_build_object(
		'id', v_salida_id,
		'fecha', v_fecha,
		'tipo', 'consumo',
		'nombre_producto', v_nombre,
		'cantidad', p_cantidad,
		'presentacion', p_presentacion,
		'unidades', v_unidades,
		'monto', v_monto,
		'nota', btrim(p_nota)
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.registrar_salida_caja(text, text, numeric, text, uuid, uuid, integer, text) TO authenticated;

-- ============================================================================
-- 17 bis) Consumo interno con varios productos
--
-- La cajera puede retirar varios productos en un mismo consumo interno. Todo
-- se registra en una sola transacción: si a uno le falta stock, no se descuenta
-- nada. Cada producto queda como una fila de `salidas_caja` con la misma nota
-- (el comentario de quién lo retiró), así el administrador ve el detalle y el
-- motivo de cada movimiento.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.registrar_consumo_interno(
	p_almacen uuid,
	p_items jsonb,
	p_nota text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_central uuid;
	v_almacen uuid;
	v_item jsonb;
	v_producto_texto text;
	v_cantidad_texto text;
	v_producto uuid;
	v_cantidad integer;
	v_presentacion text;
	v_nombre text;
	v_precio numeric(12, 2);
	v_stock integer;
	v_factor integer;
	v_unidades_por_bulto integer;
	v_unidades_por_caja integer;
	v_unidades integer;
	v_monto numeric(12, 2);
	v_salida_id bigint;
	v_detalle jsonb := '[]'::jsonb;
	v_total numeric(12, 2) := 0;
	v_total_unidades integer := 0;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para registrar una salida de caja.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol = 'caja'
	) THEN
		RAISE EXCEPTION 'Solo el rol de caja puede registrar salidas de caja.';
	END IF;

	IF p_nota IS NULL OR length(btrim(p_nota)) = 0 THEN
		RAISE EXCEPTION 'Escribí una nota: quién retiró los productos o por qué.';
	END IF;

	IF p_items IS NULL
		OR jsonb_typeof(p_items) <> 'array'
		OR jsonb_array_length(p_items) = 0 THEN
		RAISE EXCEPTION 'Agregá al menos un producto al consumo interno.';
	END IF;

	SELECT a.id INTO v_central
	FROM public.almacenes a
	WHERE a.tipo = 'central'
	LIMIT 1;

	IF v_central IS NULL THEN
		RAISE EXCEPTION 'No hay un almacén principal configurado.';
	END IF;

	v_almacen := coalesce(p_almacen, v_central);

	IF NOT EXISTS (
		SELECT 1 FROM public.almacenes a
		WHERE a.id = v_almacen AND a.activo
	) THEN
		RAISE EXCEPTION 'El almacén elegido no existe o está inactivo.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
	LOOP
		v_producto_texto := btrim(coalesce(v_item->>'producto_id', ''));
		IF v_producto_texto !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
			RAISE EXCEPTION 'Hay un producto inválido en el consumo interno.';
		END IF;
		v_producto := v_producto_texto::uuid;

		v_cantidad_texto := btrim(coalesce(v_item->>'cantidad', ''));
		IF v_cantidad_texto !~ '^[0-9]+$' THEN
			RAISE EXCEPTION 'La cantidad de cada producto debe ser un entero mayor a 0.';
		END IF;
		v_cantidad := v_cantidad_texto::integer;
		IF v_cantidad <= 0 THEN
			RAISE EXCEPTION 'La cantidad de cada producto debe ser un entero mayor a 0.';
		END IF;

		v_presentacion := coalesce(nullif(btrim(v_item->>'presentacion'), ''), 'unidad');
		IF v_presentacion NOT IN ('unidad', 'bulto', 'caja') THEN
			RAISE EXCEPTION 'Elegí una presentación válida.';
		END IF;

		-- Bloquea el producto hasta el final de la transacción para no dejar
		-- stock negativo si dos consumos o ventas coinciden.
		SELECT p.nombre, p.precio, p.stock, p.unidades_por_bulto, p.unidades_por_caja
		INTO v_nombre, v_precio, v_stock, v_unidades_por_bulto, v_unidades_por_caja
		FROM public.productos p
		WHERE p.id = v_producto
		FOR UPDATE;

		IF NOT FOUND THEN
			RAISE EXCEPTION 'Uno de los productos elegidos ya no existe.';
		END IF;

		v_factor := CASE v_presentacion
			WHEN 'bulto' THEN greatest(coalesce(v_unidades_por_bulto, 1), 1)
			WHEN 'caja' THEN greatest(coalesce(v_unidades_por_caja, 1), 1)
			ELSE 1
		END;

		v_unidades := v_cantidad * v_factor;

		IF v_almacen = v_central THEN
			IF v_stock < v_unidades THEN
				RAISE EXCEPTION 'No hay stock suficiente de «%» en la sede principal (disponible: % unidades).', v_nombre, v_stock;
			END IF;

			UPDATE public.productos
			SET stock = stock - v_unidades
			WHERE id = v_producto;
		ELSE
			SELECT e.stock INTO v_stock
			FROM public.existencias e
			WHERE e.almacen_id = v_almacen AND e.producto_id = v_producto
			FOR UPDATE;

			IF NOT FOUND THEN
				v_stock := 0;
			END IF;

			IF v_stock < v_unidades THEN
				RAISE EXCEPTION 'No hay stock suficiente de «%» en el puesto (disponible: % unidades).', v_nombre, v_stock;
			END IF;

			UPDATE public.existencias
			SET stock = stock - v_unidades, actualizado_en = now()
			WHERE almacen_id = v_almacen AND producto_id = v_producto;
		END IF;

		-- El monto del consumo es solo un valor de referencia (precio de venta);
		-- no se suma ni se resta de la caja.
		v_monto := v_precio * v_unidades;
		v_total := v_total + v_monto;
		v_total_unidades := v_total_unidades + v_unidades;

		INSERT INTO public.salidas_caja
			(usuario_id, usuario_email, tipo, almacen_id, producto_id, nombre_producto,
			 cantidad, presentacion, unidades, monto, nota)
		VALUES
			(v_usuario, v_email, 'consumo', v_almacen, v_producto, v_nombre,
			 v_cantidad, v_presentacion, v_unidades, v_monto, btrim(p_nota))
		RETURNING id INTO v_salida_id;

		v_detalle := v_detalle || jsonb_build_object(
			'id', v_salida_id,
			'producto_id', v_producto,
			'nombre_producto', v_nombre,
			'cantidad', v_cantidad,
			'presentacion', v_presentacion,
			'unidades', v_unidades,
			'monto', v_monto
		);
	END LOOP;

	RETURN jsonb_build_object(
		'tipo', 'consumo',
		'items', v_detalle,
		'unidades', v_total_unidades,
		'monto', v_total,
		'nota', btrim(p_nota)
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.registrar_consumo_interno(uuid, jsonb, text) TO authenticated;

-- Reemplaza el cierre manual para restar los gastos en efectivo y vincular
-- las salidas al cierre. También permite cerrar si solo hay salidas.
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
	v_gastos numeric(12, 2);
	v_conversiones numeric(12, 2);
	v_neto numeric(12, 2);
	v_desde timestamptz;
	v_desde_salidas timestamptz;
	v_desde_conversiones timestamptz;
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

	-- El equivalente en pesos de los bolívares recibidos se resta del efectivo:
	-- ese dinero no está en la caja en COP.
	SELECT coalesce(sum(monto_cop), 0), min(fecha)
	INTO v_conversiones, v_desde_conversiones
	FROM public.conversiones_moneda
	WHERE cierre_id IS NULL;

	IF v_cantidad = 0
		AND NOT EXISTS (SELECT 1 FROM public.salidas_caja WHERE cierre_id IS NULL)
		AND v_conversiones = 0 THEN
		RAISE EXCEPTION 'No hay movimientos para cerrar.';
	END IF;

	v_desde := least(v_desde, v_desde_salidas, v_desde_conversiones);
	v_neto := v_total - v_gastos - v_conversiones;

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
		(usuario_id, usuario_email, desde, hasta, cantidad, total, gastos, conversiones, neto, detalle)
	VALUES
		(v_usuario, v_email, v_desde, v_hasta, v_cantidad, v_total, v_gastos, v_conversiones, v_neto, v_detalle)
	RETURNING id INTO v_cierre_id;

	UPDATE public.ventas SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.salidas_caja SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.conversiones_moneda SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;

	RETURN jsonb_build_object(
		'id', v_cierre_id,
		'fecha', v_hasta,
		'usuario_email', v_email,
		'desde', v_desde,
		'hasta', v_hasta,
		'cantidad', v_cantidad,
		'total', v_total,
		'gastos', v_gastos,
		'conversiones', v_conversiones,
		'neto', v_neto,
		'detalle', v_detalle
	);
END;
$$;

GRANT EXECUTE ON FUNCTION public.cerrar_caja() TO authenticated;

-- Cierre automático: misma mecánica, sin usuario. También cierra las salidas
-- pendientes y resta los gastos en efectivo.
CREATE OR REPLACE FUNCTION public.cerrar_caja_automatico()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_cantidad integer;
	v_total numeric(12, 2);
	v_gastos numeric(12, 2);
	v_conversiones numeric(12, 2);
	v_neto numeric(12, 2);
	v_desde timestamptz;
	v_desde_salidas timestamptz;
	v_desde_conversiones timestamptz;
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

	IF v_cantidad = 0
		AND NOT EXISTS (SELECT 1 FROM public.salidas_caja WHERE cierre_id IS NULL)
		AND v_conversiones = 0 THEN
		RETURN jsonb_build_object('cerrado', false);
	END IF;

	v_desde := least(v_desde, v_desde_salidas, v_desde_conversiones);
	v_neto := v_total - v_gastos - v_conversiones;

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
		(usuario_id, usuario_email, desde, hasta, cantidad, total, gastos, conversiones, neto, detalle)
	VALUES
		(NULL, 'Sistema (automático)', v_desde, v_hasta, v_cantidad, v_total, v_gastos, v_conversiones, v_neto, v_detalle)
	RETURNING id INTO v_cierre_id;

	UPDATE public.ventas SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.salidas_caja SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;
	UPDATE public.conversiones_moneda SET cierre_id = v_cierre_id WHERE cierre_id IS NULL;

	RETURN jsonb_build_object(
		'cerrado', true,
		'id', v_cierre_id,
		'cantidad', v_cantidad,
		'total', v_total,
		'gastos', v_gastos,
		'conversiones', v_conversiones,
		'neto', v_neto
	);
END;
$$;

REVOKE ALL ON FUNCTION public.cerrar_caja_automatico() FROM PUBLIC, anon, authenticated;

-- Cierre semanal/mensual: suma también los gastos y el neto de los cierres
-- diarios del período.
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
		coalesce(sum(gastos), 0), coalesce(sum(conversiones), 0), coalesce(sum(neto), 0)
	INTO v_cierres, v_ventas, v_total, v_gastos, v_conversiones, v_neto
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
		(tipo, desde, hasta, cierres, ventas, total, gastos, conversiones, neto, detalle)
	VALUES
		(p_tipo, v_desde, v_hasta, v_cierres, v_ventas, v_total, v_gastos, v_conversiones, v_neto, v_detalle)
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
		'gastos', v_gastos,
		'conversiones', v_conversiones,
		'neto', v_neto,
		'detalle', v_detalle
	);
END;
$$;

REVOKE ALL ON FUNCTION public.generar_cierre_periodo(text, timestamptz) FROM PUBLIC, anon, authenticated;

-- ============================================================================
-- 18) Cambio de moneda: bolívares (VES) a pesos colombianos (COP)
--
-- El administrador carga una tasa por día (en hora de Venezuela) y los
-- usuarios autorizados registran conversiones. El único dato que se ingresa es
-- el monto en bolívares: el resultado en COP siempre lo calcula la base con la
-- tasa vigente, se guarda en el movimiento y se descuenta al cerrar la caja.
-- Cada registro guarda quién lo hizo y la tasa usada para que el administrador
-- pueda auditarlo después.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.tasas_cambio (
	fecha date PRIMARY KEY DEFAULT (now() AT TIME ZONE 'America/Caracas')::date,
	tasa numeric(16, 6) NOT NULL CHECK (tasa > 0),
	registrado_por uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	registrado_email text,
	creado_en timestamptz NOT NULL DEFAULT now(),
	actualizado_en timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.conversiones_moneda (
	id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
	fecha timestamptz NOT NULL DEFAULT now(),
	fecha_cambio date NOT NULL,
	usuario_id uuid REFERENCES auth.users (id) ON DELETE SET NULL,
	usuario_email text,
	monto_ves numeric(16, 2) NOT NULL CHECK (monto_ves > 0),
	tasa numeric(16, 6) NOT NULL CHECK (tasa > 0),
	monto_cop numeric(16, 2) NOT NULL CHECK (monto_cop > 0),
	cierre_id bigint REFERENCES public.cierres_caja (id) ON DELETE SET NULL
);

CREATE INDEX IF NOT EXISTS conversiones_moneda_fecha_idx
	ON public.conversiones_moneda (fecha DESC);

-- Lectura para todos los usuarios con sesión (caja consulta la tasa y el
-- administrador audita los movimientos). Las altas se hacen solo por RPC,
-- con validación de rol en el servidor.
ALTER TABLE public.tasas_cambio ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "tasas_cambio_lectura" ON public.tasas_cambio;
CREATE POLICY "tasas_cambio_lectura" ON public.tasas_cambio
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.tasas_cambio TO authenticated;

ALTER TABLE public.conversiones_moneda ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "conversiones_moneda_lectura" ON public.conversiones_moneda;
CREATE POLICY "conversiones_moneda_lectura" ON public.conversiones_moneda
	FOR SELECT TO authenticated
	USING (true);

GRANT SELECT ON public.conversiones_moneda TO authenticated;

-- Instalaciones anteriores: se sacan los campos que ya no se usan y se agrega
-- el vínculo con el cierre de caja. Los movimientos ya registrados conservan
-- su monto y su tasa; solo quedan marcados como pendientes de cierre.
DROP INDEX IF EXISTS public.conversiones_moneda_destino_idx;
ALTER TABLE public.conversiones_moneda DROP COLUMN IF EXISTS nota;
ALTER TABLE public.conversiones_moneda DROP COLUMN IF EXISTS destino;
ALTER TABLE public.conversiones_moneda
	ADD COLUMN IF NOT EXISTS cierre_id bigint REFERENCES public.cierres_caja (id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS conversiones_moneda_cierre_id_idx
	ON public.conversiones_moneda (cierre_id);

-- Carga o reemplaza la tasa del día. Solo administradores.
DROP FUNCTION IF EXISTS public.guardar_tasa_cambio(numeric);
DROP FUNCTION IF EXISTS public.guardar_tasa_cambio(numeric, date);

CREATE OR REPLACE FUNCTION public.guardar_tasa_cambio(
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
		RAISE EXCEPTION 'Tenés que iniciar sesión para cargar la tasa de cambio.';
	END IF;

	IF NOT public.es_administrador() THEN
		RAISE EXCEPTION 'Solo un administrador puede cargar la tasa de cambio.';
	END IF;

	IF p_tasa IS NULL OR p_tasa <= 0 THEN
		RAISE EXCEPTION 'La tasa debe ser un número mayor a 0 (COP por bolívar).';
	END IF;

	v_tasa := round(p_tasa, 6);
	IF v_tasa <= 0 THEN
		RAISE EXCEPTION 'La tasa es demasiado chica. Usá al menos 0,000001.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.tasas_cambio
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

REVOKE ALL ON FUNCTION public.guardar_tasa_cambio(numeric, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.guardar_tasa_cambio(numeric, date) TO authenticated;

-- Registra la conversión leyendo la tasa del día desde la base (no confía en
-- lo que mande el navegador) y guardando una copia de esa tasa en el movimiento.
-- El equivalente en pesos queda pendiente de descontar en el próximo cierre.
DROP FUNCTION IF EXISTS public.registrar_conversion(numeric, text, text);

CREATE OR REPLACE FUNCTION public.registrar_conversion(
	p_monto_ves numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
	v_usuario uuid := auth.uid();
	v_email text;
	v_fecha date := (now() AT TIME ZONE 'America/Caracas')::date;
	v_tasa numeric(16, 6);
	v_monto_cop numeric(16, 2);
	v_id bigint;
	v_fecha_hora timestamptz;
BEGIN
	IF v_usuario IS NULL THEN
		RAISE EXCEPTION 'Tenés que iniciar sesión para registrar una conversión.';
	END IF;

	IF NOT EXISTS (
		SELECT 1 FROM public.perfiles p
		WHERE p.id = v_usuario AND p.rol IN ('caja', 'administrador')
	) THEN
		RAISE EXCEPTION 'Solo el personal autorizado puede registrar conversiones.';
	END IF;

	IF p_monto_ves IS NULL OR p_monto_ves <= 0 THEN
		RAISE EXCEPTION 'El monto en bolívares debe ser mayor a 0.';
	END IF;

	SELECT t.tasa INTO v_tasa
	FROM public.tasas_cambio t
	WHERE t.fecha = v_fecha;

	IF v_tasa IS NULL THEN
		RAISE EXCEPTION 'No hay tasa de cambio cargada para hoy. Pedile al administrador que la ingrese.';
	END IF;

	-- Los COP se manejan sin centavos en todo el sistema.
	v_monto_cop := round(p_monto_ves * v_tasa, 0);
	IF v_monto_cop <= 0 THEN
		RAISE EXCEPTION 'El monto convertido debe ser mayor a 0 pesos.';
	END IF;

	SELECT u.email INTO v_email FROM auth.users u WHERE u.id = v_usuario;

	INSERT INTO public.conversiones_moneda
		(fecha, fecha_cambio, usuario_id, usuario_email, monto_ves, tasa, monto_cop)
	VALUES
		(now(), v_fecha, v_usuario, v_email, p_monto_ves, v_tasa, v_monto_cop)
	RETURNING id, fecha INTO v_id, v_fecha_hora;

	RETURN jsonb_build_object(
		'id', v_id,
		'fecha', v_fecha_hora,
		'fecha_cambio', v_fecha,
		'monto_ves', p_monto_ves,
		'tasa', v_tasa,
		'monto_cop', v_monto_cop,
		'cierre_id', NULL
	);
END;
$$;

REVOKE ALL ON FUNCTION public.registrar_conversion(numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_conversion(numeric) TO authenticated;

-- ============================================================================
-- PARA PROMOVER UN USUARIO A ADMINISTRADOR (descomentar y ajustar el email):
-- UPDATE perfiles SET rol = 'administrador' WHERE email = 'tu@email.com';
-- También podés cambiarlo desde la app (Usuarios) o desde el Table Editor.
-- ============================================================================
