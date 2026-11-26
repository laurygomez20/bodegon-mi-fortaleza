import type { SupabaseClient } from '@supabase/supabase-js';
import { esUuid } from './almacenes.ts';
import { esPresentacion, type Presentacion } from './ventas.ts';

/** Tipos de salida que puede registrar la cajera. */
export type TipoSalida = 'gasto' | 'consumo';

export const TIPOS_SALIDA: {
	valor: TipoSalida;
	etiqueta: string;
	descripcion: string;
}[] = [
	{
		valor: 'gasto',
		etiqueta: 'Gasto / pago del local',
		descripcion: 'Un pago o gasto que hizo la cajera con plata del local.'
	},
	{
		valor: 'consumo',
		etiqueta: 'Consumo interno',
		descripcion: 'Un producto que retiró un dueño, familiar o empleado.'
	}
];

export function esTipoSalida(valor: string): valor is TipoSalida {
	return valor === 'gasto' || valor === 'consumo';
}

export function etiquetaTipoSalida(tipo: string): string {
	return TIPOS_SALIDA.find((opcion) => opcion.valor === tipo)?.etiqueta ?? tipo;
}

/**
 * Salida de caja registrada.
 *
 * - En un `gasto`, `monto` es el dinero que salió de caja y `medio_pago` cómo
 *   se pagó.
 * - En un `consumo`, `monto` es solo el valor de referencia al precio de venta
 *   (no afecta la caja) y se guardan el producto y las unidades descontadas.
 */
export interface SalidaCaja {
	id: number;
	fecha: string;
	usuario_email: string | null;
	tipo: TipoSalida;
	almacen_id: string | null;
	producto_id: string | null;
	nombre_producto: string | null;
	cantidad: number | null;
	presentacion: Presentacion | null;
	unidades: number | null;
	monto: number;
	medio_pago: string | null;
	nota: string;
	cierre_id: number | null;
}

/** Producto que se retira en un consumo interno. */
export interface ItemConsumo {
	producto_id: string;
	cantidad: number;
	presentacion: Presentacion;
}

/**
 * Lee y valida el JSON de productos que llega del formulario de consumo
 * interno. La base vuelve a validar el stock al descontar.
 */
export function leerItemsConsumo(texto: string): {
	items: ItemConsumo[] | null;
	error: string | null;
} {
	let items: unknown;
	try {
		items = JSON.parse(texto);
	} catch {
		return { items: null, error: 'No se pudo leer el detalle del consumo interno.' };
	}

	if (!Array.isArray(items) || items.length === 0) {
		return { items: null, error: 'Agregá al menos un producto al consumo interno.' };
	}

	for (const item of items as Partial<ItemConsumo>[]) {
		const presentacion = item?.presentacion ?? 'unidad';
		if (
			typeof item?.producto_id !== 'string' ||
			!esUuid(item.producto_id) ||
			!Number.isInteger(item?.cantidad) ||
			(item.cantidad ?? 0) <= 0 ||
			!esPresentacion(presentacion)
		) {
			return {
				items: null,
				error: 'Hay un producto con una cantidad o presentación inválida. Revisá el consumo.'
			};
		}
		item.presentacion = presentacion;
	}

	return { items: items as ItemConsumo[], error: null };
}

function normalizarSalida(fila: SalidaCaja): SalidaCaja {
	return {
		...fila,
		cantidad: fila.cantidad === null ? null : Math.max(0, Number(fila.cantidad) || 0),
		unidades: fila.unidades === null ? null : Math.max(0, Number(fila.unidades) || 0),
		monto: Math.max(0, Number(fila.monto) || 0)
	};
}

/** Últimas salidas registradas, de la más nueva a la más vieja. */
export async function listarSalidas(cliente: SupabaseClient, limite = 50): Promise<SalidaCaja[]> {
	const { data, error } = await cliente
		.from('salidas_caja')
		.select('*')
		.order('fecha', { ascending: false })
		.limit(limite)
		.returns<SalidaCaja[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarSalida);
}

/** Salidas que todavía no fueron cerradas (para los totales de la caja abierta). */
export async function listarSalidasAbiertas(cliente: SupabaseClient): Promise<SalidaCaja[]> {
	const { data, error } = await cliente
		.from('salidas_caja')
		.select('*')
		.is('cierre_id', null)
		.order('fecha')
		.returns<SalidaCaja[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarSalida);
}

/** Gastos en efectivo de las salidas indicadas. */
export function gastosEnEfectivo(salidas: SalidaCaja[]): number {
	return salidas
		.filter((salida) => salida.tipo === 'gasto' && salida.medio_pago === 'efectivo')
		.reduce((suma, salida) => suma + salida.monto, 0);
}

/** Valor de referencia de los consumos internos (no afecta la caja). */
export function valorConsumoInterno(salidas: SalidaCaja[]): number {
	return salidas
		.filter((salida) => salida.tipo === 'consumo')
		.reduce((suma, salida) => suma + salida.monto, 0);
}
