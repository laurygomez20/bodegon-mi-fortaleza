import type { SupabaseClient } from '@supabase/supabase-js';

/** Presentaciones que se pueden vender al mayor. */
export type PresentacionMayor = 'bulto' | 'caja' | 'bandeja';

export const PRESENTACIONES_MAYOR: {
	valor: PresentacionMayor;
	etiqueta: string;
	plural: string;
}[] = [
	{ valor: 'bulto', etiqueta: 'Bulto', plural: 'bultos' },
	{ valor: 'caja', etiqueta: 'Caja', plural: 'cajas' },
	{ valor: 'bandeja', etiqueta: 'Bandeja', plural: 'bandejas' }
];

export function esPresentacionMayor(valor: string): valor is PresentacionMayor {
	return valor === 'bulto' || valor === 'caja' || valor === 'bandeja';
}

/** Nombre de la presentación al mayor («Bulto», «Caja», «Bandeja»). */
export function etiquetaPresentacionMayor(presentacion: PresentacionMayor): string {
	return (
		PRESENTACIONES_MAYOR.find((opcion) => opcion.valor === presentacion)?.etiqueta ?? presentacion
	);
}

/** Precio especial por bulto, caja o bandeja, más barato que el precio unitario. */
export interface PrecioMayor {
	id: string;
	producto_id: string;
	presentacion: PresentacionMayor;
	unidades: number;
	precio: number;
	creado_en: string;
}

export type PrecioMayorNuevo = Omit<PrecioMayor, 'id' | 'creado_en'>;

function normalizarPrecio(fila: PrecioMayor): PrecioMayor {
	return {
		...fila,
		unidades: Math.max(1, Number(fila.unidades) || 1),
		precio: Math.max(0, Number(fila.precio) || 0)
	};
}

export async function listarPreciosMayor(cliente: SupabaseClient): Promise<PrecioMayor[]> {
	const { data, error } = await cliente
		.from('precios_mayor')
		.select('*')
		.order('creado_en')
		.returns<PrecioMayor[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarPrecio);
}

export async function crearPrecioMayor(
	precioMayor: PrecioMayorNuevo,
	cliente: SupabaseClient
): Promise<PrecioMayor> {
	const { data, error } = await cliente.from('precios_mayor').insert(precioMayor).select().single();
	if (error) throw new Error(error.message);
	return normalizarPrecio(data as PrecioMayor);
}

export async function actualizarPrecioMayor(
	id: string,
	cambios: PrecioMayorNuevo,
	cliente: SupabaseClient
): Promise<PrecioMayor> {
	const { data, error } = await cliente
		.from('precios_mayor')
		.update(cambios)
		.eq('id', id)
		.select()
		.maybeSingle();
	if (error) throw new Error(error.message);
	if (!data) {
		throw new Error('No se encontró el precio al mayor o no tenés permiso para editarlo.');
	}
	return normalizarPrecio(data as PrecioMayor);
}

export async function eliminarPrecioMayor(id: string, cliente: SupabaseClient): Promise<void> {
	const { data, error } = await cliente.from('precios_mayor').delete().eq('id', id).select('id');
	if (error) throw new Error(error.message);
	if (!data || data.length === 0) {
		throw new Error('No se encontró el precio al mayor o no tenés permiso para eliminarlo.');
	}
}

/** Agrupa los precios al mayor por producto para mostrarlos en Ventas. */
export function preciosPorProducto(precios: PrecioMayor[]): Map<string, PrecioMayor[]> {
	const mapa = new Map<string, PrecioMayor[]>();
	for (const precio of precios) {
		const lista = mapa.get(precio.producto_id) ?? [];
		lista.push(precio);
		mapa.set(precio.producto_id, lista);
	}
	return mapa;
}
