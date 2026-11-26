import type { SupabaseClient } from '@supabase/supabase-js';
import { listarProductos, type Producto } from './productos.ts';

export type TipoAlmacen = 'central' | 'puesto';

export interface Almacen {
	id: string;
	nombre: string;
	tipo: TipoAlmacen;
	dia: string | null;
	activo: boolean;
	creado_en: string;
}

export interface Existencia {
	almacen_id: string;
	producto_id: string;
	stock: number;
}

const DIAS: Record<string, string> = {
	sabado: 'sábados',
	domingo: 'domingos'
};

/** «sábados», «domingos»… o null si el almacén no tiene día fijo. */
export function etiquetaDia(dia: string | null): string | null {
	if (!dia) return null;
	return DIAS[dia] ?? dia;
}

/** Valida el formato de un UUID (para no mandar basura a la base). */
export function esUuid(valor: string): boolean {
	return /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(valor);
}

function normalizarAlmacen(fila: Almacen): Almacen {
	return { ...fila, activo: fila.activo !== false };
}

export async function listarAlmacenes(
	cliente: SupabaseClient,
	soloActivos = true
): Promise<Almacen[]> {
	let consulta = cliente.from('almacenes').select('*').order('tipo').order('nombre');
	if (soloActivos) consulta = consulta.eq('activo', true);

	const { data, error } = await consulta.returns<Almacen[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarAlmacen);
}

export async function listarExistencias(
	cliente: SupabaseClient,
	almacenId?: string
): Promise<Existencia[]> {
	let consulta = cliente.from('existencias').select('almacen_id, producto_id, stock');

	if (almacenId) consulta = consulta.eq('almacen_id', almacenId);

	const { data, error } = await consulta.returns<Existencia[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map((fila) => ({ ...fila, stock: Number(fila.stock) || 0 }));
}

export function almacenCentral(almacenes: Almacen[]): Almacen | null {
	return almacenes.find((almacen) => almacen.tipo === 'central') ?? null;
}

export function puestos(almacenes: Almacen[]): Almacen[] {
	return almacenes.filter((almacen) => almacen.tipo === 'puesto');
}

export function claveExistencia(almacenId: string, productoId: string): string {
	return `${almacenId}:${productoId}`;
}

/** Índice «almacén:producto» → stock, para mostrar la tabla de existencias. */
export function mapaExistencias(existencias: Existencia[]): Map<string, number> {
	const mapa = new Map<string, number>();
	for (const existencia of existencias) {
		mapa.set(claveExistencia(existencia.almacen_id, existencia.producto_id), existencia.stock);
	}
	return mapa;
}

/**
 * Stock de un producto en un almacén. La sede principal usa `productos.stock`
 * (que el trigger mantiene igual a su fila de `existencias`); los puestos usan
 * la tabla `existencias`.
 */
export function stockEnAlmacen(
	producto: Producto,
	almacen: Almacen,
	existencias: Map<string, number>
): number {
	if (almacen.tipo === 'central') return producto.stock;
	return existencias.get(claveExistencia(almacen.id, producto.id)) ?? 0;
}

/**
 * Productos con stock en un almacén, con `stock` reemplazado por el del
 * almacén elegido. Se usa en Ventas para que el cajero vea y
 * descuente el stock correcto según el puesto desde el que está vendiendo.
 */
export async function productosConStock(
	almacen: Almacen,
	cliente: SupabaseClient
): Promise<Producto[]> {
	// Se lanza la consulta de productos primero y, en almacenes no centrales,
	// se pide el stock en paralelo (en el central ese stock es el del producto).
	const productosPromesa = listarProductos(cliente);

	if (almacen.tipo === 'central') {
		const productos = await productosPromesa;
		return productos.filter((producto) => producto.stock > 0);
	}

	const [productos, existencias] = await Promise.all([
		productosPromesa,
		listarExistencias(cliente, almacen.id)
	]);
	const stockPorProducto = new Map(existencias.map((fila) => [fila.producto_id, fila.stock]));

	return productos
		.map((producto) => ({ ...producto, stock: stockPorProducto.get(producto.id) ?? 0 }))
		.filter((producto) => producto.stock > 0);
}
