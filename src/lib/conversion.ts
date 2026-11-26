import type { SupabaseClient } from '@supabase/supabase-js';

/** Tasa vigente para un día (fecha en formato YYYY-MM-DD de Venezuela). */
export interface TasaCambio {
	fecha: string;
	tasa: number;
	registrado_email: string | null;
	creado_en: string;
	actualizado_en: string;
}

/** Tasa de ventas del día, usada al facturar con pago digital. */
export interface TasaVenta {
	fecha: string;
	tasa: number;
	registrado_email: string | null;
	creado_en: string;
	actualizado_en: string;
}

/**
 * Movimiento VES → COP ya registrado.
 *
 * `monto_cop` es el equivalente en pesos que se resta al cerrar la caja: el
 * local recibió bolívares en lugar de esos pesos, así que no deben contarse
 * como efectivo disponible.
 */
export interface ConversionMoneda {
	id: number;
	fecha: string;
	fecha_cambio: string;
	usuario_email: string | null;
	monto_ves: number;
	tasa: number;
	monto_cop: number;
	cierre_id: number | null;
}

/** Importes con coma decimal o con separador de miles ("1.234,5" también funciona). */
export function numero(texto: string): number {
	const limpio = String(texto ?? '').trim();
	if (!limpio) return 0;
	const normalizado =
		limpio.includes(',') && limpio.includes('.')
			? limpio.replace(/\./g, '').replace(',', '.')
			: limpio.replace(',', '.');
	return Number(normalizado);
}

/**
 * Resultado en pesos enteros, igual que lo que calcula y guarda la función SQL.
 * Los COP se manejan sin centavos en todo el sistema.
 */
export function calcularCop(montoVes: number, tasa: number): number {
	const ves = Number(montoVes);
	const cambio = Number(tasa);
	if (!Number.isFinite(ves) || !Number.isFinite(cambio) || ves <= 0 || cambio <= 0) return 0;
	return Math.round(ves * cambio);
}

/**
 * Equivalente en bolívares de un total en pesos (COP / tasa de ventas).
 * Coincide con el `round(total / tasa, 2)` que hace la base al guardar la venta.
 */
export function calcularVes(totalCop: number, tasa: number): number {
	const cop = Number(totalCop);
	const cambio = Number(tasa);
	if (!Number.isFinite(cop) || !Number.isFinite(cambio) || cop <= 0 || cambio <= 0) return 0;
	return Math.round((cop / cambio) * 100) / 100;
}

function normalizarTasa(fila: TasaCambio): TasaCambio {
	return { ...fila, tasa: Number(fila.tasa) || 0 };
}

function normalizarConversion(fila: ConversionMoneda): ConversionMoneda {
	return {
		...fila,
		monto_ves: Math.max(0, Number(fila.monto_ves) || 0),
		tasa: Math.max(0, Number(fila.tasa) || 0),
		monto_cop: Math.max(0, Number(fila.monto_cop) || 0)
	};
}

/** Tasa cargada para el día indicado; `null` si todavía no se cargó. */
export async function obtenerTasaCambio(
	cliente: SupabaseClient,
	fecha: string
): Promise<TasaCambio | null> {
	const { data, error } = await cliente
		.from('tasas_cambio')
		.select('*')
		.eq('fecha', fecha)
		.maybeSingle();
	if (error) throw new Error(error.message);
	return data ? normalizarTasa(data as TasaCambio) : null;
}

/** Tasa de ventas cargada para el día indicado; `null` si no hay. */
export async function obtenerTasaVenta(
	cliente: SupabaseClient,
	fecha: string
): Promise<TasaVenta | null> {
	const { data, error } = await cliente
		.from('tasas_venta')
		.select('*')
		.eq('fecha', fecha)
		.maybeSingle();
	if (error) throw new Error(error.message);
	return data ? normalizarTasa(data as TasaVenta) : null;
}

/**
 * Últimos movimientos de cambio de moneda, del más nuevo al más viejo.
 * Si se indica `fechaCambio` (YYYY-MM-DD de Venezuela), solo devuelve los
 * cambios registrados ese día.
 */
export async function listarConversiones(
	cliente: SupabaseClient,
	limite = 100,
	fechaCambio?: string
): Promise<ConversionMoneda[]> {
	let consulta = cliente
		.from('conversiones_moneda')
		.select('*')
		.order('fecha', { ascending: false })
		.limit(limite);

	if (fechaCambio) consulta = consulta.eq('fecha_cambio', fechaCambio);

	const { data, error } = await consulta.returns<ConversionMoneda[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarConversion);
}

/** Conversiones que todavía no quedaron incluidas en un cierre de caja. */
export async function listarConversionesAbiertas(
	cliente: SupabaseClient
): Promise<ConversionMoneda[]> {
	const { data, error } = await cliente
		.from('conversiones_moneda')
		.select('*')
		.is('cierre_id', null)
		.order('fecha', { ascending: false })
		.returns<ConversionMoneda[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarConversion);
}
