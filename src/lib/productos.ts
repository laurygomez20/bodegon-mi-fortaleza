import type { SupabaseClient } from '@supabase/supabase-js';

export interface Producto {
	id: string;
	codigo_barra: string | null;
	nombre: string;
	precio: number;
	stock: number;
	/** Nivel de stock a partir del cual se avisa que hay que reponer. */
	stock_minimo: number;
	unidades_por_bulto: number;
	unidades_por_caja: number;
	created_at: string;
}

export type ProductoNuevo = Omit<Producto, 'id' | 'created_at'>;

export type CambiosProducto = Partial<
	Pick<
		Producto,
		| 'nombre'
		| 'codigo_barra'
		| 'precio'
		| 'stock'
		| 'stock_minimo'
		| 'unidades_por_bulto'
		| 'unidades_por_caja'
	>
>;

/**
 * Nivel de alerta: la app avisa cuando al producto le quedan 5 unidades o menos.
 * Es un valor fijo, no se configura por producto.
 */
export const STOCK_MINIMO_POR_DEFECTO = 5;

/**
 * Máximo de bultos que se pueden agregar en una sola operación (alta, edición
 * o reposición). Se guarda el stock en unidades, así que el límite real es
 * este número multiplicado por las unidades que trae el bulto.
 */
export const MAXIMO_BULTOS_POR_OPERACION = 100;

/** ¿Al producto le quedan 5 unidades o menos? */
export function esStockBajo(producto: Pick<Producto, 'stock'>): boolean {
	return producto.stock <= STOCK_MINIMO_POR_DEFECTO;
}

/** Productos que necesitan reposición, de menor a mayor stock. */
export function productosConStockBajo(productos: Producto[]): Producto[] {
	return productos
		.filter(esStockBajo)
		.sort((a, b) => a.stock - b.stock || a.nombre.localeCompare(b.nombre, 'es'));
}

/**
 * Normaliza una fila de la base: los numéricos pueden llegar como texto y los
 * factores de presentación pueden faltar si todavía no se ejecutó el SQL.
 */
function normalizarProducto(fila: Producto): Producto {
	const stockMinimo = Number(fila.stock_minimo);
	return {
		...fila,
		precio: Number(fila.precio) || 0,
		stock: Number(fila.stock) || 0,
		stock_minimo: Number.isFinite(stockMinimo)
			? Math.max(0, stockMinimo)
			: STOCK_MINIMO_POR_DEFECTO,
		unidades_por_bulto: Math.max(1, Number(fila.unidades_por_bulto) || 1),
		unidades_por_caja: Math.max(1, Number(fila.unidades_por_caja) || 1)
	};
}

/**
 * Traduce errores de Supabase/Postgres a mensajes en español pensados
 * para mostrarle al usuario.
 */
export function traducirError(error: unknown): string {
	const mensaje = error instanceof Error ? error.message : String(error);

	// Columna nueva de stock mínimo: falta correr el script SQL
	if (mensaje.includes('stock_minimo')) {
		return (
			'Falta ejecutar supabase/correcciones.sql en Supabase (SQL Editor): ' +
			'agrega el stock mínimo por producto.'
		);
	}

	// Sección de cambio de moneda: falta correr el script SQL con el bloque nuevo
	if (
		mensaje.includes('tasas_cambio') ||
		mensaje.includes('conversiones_moneda') ||
		mensaje.includes('guardar_tasa_cambio') ||
		mensaje.includes('registrar_conversion')
	) {
		return (
			'Falta ejecutar supabase/correcciones.sql en Supabase (SQL Editor): ' +
			'agrega la sección de cambio de moneda (tasas y movimientos).'
		);
	}

	// Tasa de ventas y equivalente en bolívares de las facturas
	if (
		mensaje.includes('tasas_venta') ||
		mensaje.includes('tasa_venta') ||
		mensaje.includes('total_ves') ||
		mensaje.includes('guardar_tasa_venta')
	) {
		return (
			'Falta ejecutar supabase/tasa-ventas.sql en Supabase (SQL Editor): ' +
			'agrega la tasa de ventas y el total en bolívares de las facturas.'
		);
	}

	// Créditos, fiados y cuentas por cobrar
	if (
		mensaje.includes('clientes') ||
		mensaje.includes('fiados') ||
		mensaje.includes('abonos_cliente') ||
		mensaje.includes('abono_aplicaciones') ||
		mensaje.includes('crear_cliente') ||
		mensaje.includes('actualizar_cliente') ||
		mensaje.includes('registrar_fiado') ||
		mensaje.includes('registrar_abono')
	) {
		return (
			'Falta ejecutar supabase/creditos-fiados.sql en Supabase (SQL Editor): ' +
			'agrega clientes, fiados, abonos y el límite de crédito.'
		);
	}

	// Tablas o funciones que todavía no existen: falta correr el script SQL
	if (
		mensaje.includes('Could not find the table') ||
		mensaje.includes('Could not find the function') ||
		mensaje.includes('PGRST202') ||
		mensaje.includes('PGRST205') ||
		mensaje.includes('does not exist')
	) {
		return (
			'Falta ejecutar supabase/correcciones.sql en Supabase (SQL Editor): ' +
			'crea las tablas de ventas, los perfiles y los permisos de administrador.'
		);
	}
	if (mensaje.includes('productos_codigo_barra_key') || mensaje.includes('already exists')) {
		return 'Ya existe un producto con ese código de barra.';
	}
	if (mensaje.includes('productos_precio_check')) {
		return 'El precio debe ser un número mayor o igual a 0.';
	}
	if (mensaje.includes('productos_stock_check')) {
		return 'El stock debe ser un número entero mayor o igual a 0.';
	}
	if (mensaje.includes('productos_unidades_por_bulto_check')) {
		return 'Las unidades por bulto deben ser un número entero mayor o igual a 1.';
	}
	if (mensaje.includes('productos_unidades_por_caja_check')) {
		return 'Las unidades por caja deben ser un número entero mayor o igual a 1.';
	}
	if (mensaje.includes('integer out of range')) {
		return 'El valor ingresado es demasiado grande.';
	}
	if (mensaje.includes('row-level security')) {
		return 'No tenés permiso para realizar esta operación.';
	}
	if (
		mensaje.includes('fetch failed') ||
		mensaje.includes('ENOTFOUND') ||
		mensaje.includes('ECONNREFUSED')
	) {
		return 'No se pudo conectar con la base de datos.';
	}
	// Errores ya traducidos (p. ej. los de las funciones SQL) o desconocidos
	return mensaje || 'Ocurrió un error inesperado.';
}

export async function listarProductos(cliente: SupabaseClient): Promise<Producto[]> {
	const { data, error } = await cliente
		.from('productos')
		.select('*')
		.order('nombre')
		.returns<Producto[]>();
	if (error) throw new Error(error.message);
	return data.map(normalizarProducto);
}

export async function obtenerProducto(
	id: string,
	cliente: SupabaseClient
): Promise<Producto | null> {
	const { data, error } = await cliente
		.from('productos')
		.select('*')
		.eq('id', id)
		.maybeSingle<Producto>();
	if (error) throw new Error(error.message);
	return data ? normalizarProducto(data) : null;
}

export async function crearProducto(
	producto: ProductoNuevo,
	cliente: SupabaseClient
): Promise<Producto> {
	const { data, error } = await cliente.from('productos').insert(producto).select().single();
	if (error) throw new Error(error.message);
	return normalizarProducto(data as Producto);
}

export async function actualizarProducto(
	id: string,
	cambios: CambiosProducto,
	cliente: SupabaseClient
): Promise<Producto> {
	const { data, error } = await cliente
		.from('productos')
		.update(cambios)
		.eq('id', id)
		.select()
		.single();
	if (error) throw new Error(error.message);
	if (!data) throw new Error('No se encontró el producto o no tenés permiso para editarlo.');
	return normalizarProducto(data as Producto);
}

export async function eliminarProducto(id: string, cliente: SupabaseClient): Promise<void> {
	const { data, error } = await cliente.from('productos').delete().eq('id', id).select('id');
	if (error) throw new Error(error.message);
	if (!data || data.length === 0) {
		throw new Error('No se encontró el producto o no tenés permiso para eliminarlo.');
	}
}

export async function ajustarStock(
	id: string,
	stock: number,
	cliente: SupabaseClient
): Promise<Producto> {
	return actualizarProducto(id, { stock }, cliente);
}
