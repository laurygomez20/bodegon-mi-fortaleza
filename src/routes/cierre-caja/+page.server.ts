import { fail } from '@sveltejs/kit';
import { listarAbonosAbiertos, type Abono } from '#lib/creditos.ts';
import { listarConversionesAbiertas, type ConversionMoneda } from '#lib/conversion.ts';
import { formatearMoneda, UN_DIA_MS } from '#lib/formato.ts';
import { traducirError } from '#lib/productos.ts';
import { listarSalidas, listarSalidasAbiertas, type SalidaCaja } from '#lib/salidas.ts';
import type { CierreCaja, CierrePeriodo, Venta, VentaItem } from '#lib/ventas.ts';
import type { Actions, PageServerLoad } from './$types';

/** Valida una fecha real en formato YYYY-MM-DD (rechaza 2026-02-31). */
function esFechaValida(texto: string): boolean {
	if (!/^\d{4}-\d{2}-\d{2}$/.test(texto)) return false;
	const [anio, mes, dia] = texto.split('-').map(Number);
	const fecha = new Date(Date.UTC(anio, mes - 1, dia));
	return (
		fecha.getUTCFullYear() === anio && fecha.getUTCMonth() === mes - 1 && fecha.getUTCDate() === dia
	);
}

/** Orden del historial: del cierre más nuevo al más viejo, o al revés. */
export type OrdenCierres = 'reciente' | 'antiguo';

/**
 * Cierre de caja.
 *
 * - Rol `caja`: ve los movimientos abiertos del local y puede cerrar la caja.
 * - Rol `administrador`: solo consulta el historial de cierres por fecha.
 *
 * El local tiene una sola caja: las ventas abiertas son las que todavía no
 * fueron cerradas, sin importar qué usuario las registró.
 */
export const load: PageServerLoad = async ({ locals, url }) => {
	const puedeCerrar = locals.rol === 'caja';
	const fechaPedida = (url.searchParams.get('fecha') ?? '').trim();
	const fecha = esFechaValida(fechaPedida) ? fechaPedida : '';
	const orden: OrdenCierres = url.searchParams.get('orden') === 'antiguo' ? 'antiguo' : 'reciente';

	try {
		// `abonos` es una columna nueva: si todavía no se corrió
		// creditos-fiados.sql, se consulta igual sin esa columna.
		const consultarCierres = (columnas: string) => {
			let consulta = locals.supabase
				.from('cierres_caja')
				.select(columnas)
				.order('fecha', { ascending: orden === 'antiguo' });

			// Búsqueda por día en la zona horaria del comercio (Venezuela, UTC-4):
			// desde las 00:00 de ese día hasta las 00:00 del día siguiente.
			if (fecha) {
				const inicio = new Date(`${fecha}T00:00:00-04:00`);
				const fin = new Date(inicio.getTime() + UN_DIA_MS);
				consulta = consulta.gte('fecha', inicio.toISOString()).lt('fecha', fin.toISOString());
			}

			return consulta.limit(100);
		};

		const cargarHistorial = async (): Promise<CierreCaja[]> => {
			let cierresResp = await consultarCierres(
				'id, fecha, usuario_email, desde, hasta, cantidad, total, abonos, gastos, neto, detalle'
			);
			if (cierresResp.error?.message.toLowerCase().includes('abonos')) {
				cierresResp = await consultarCierres(
					'id, fecha, usuario_email, desde, hasta, cantidad, total, gastos, neto, detalle'
				);
			}
			if (cierresResp.error) throw new Error(cierresResp.error.message);

			return ((cierresResp.data ?? []) as unknown as CierreCaja[]).map((cierre) => {
				const total = Number(cierre.total) || 0;
				const abonos = Number(cierre.abonos) || 0;
				const gastos = Number(cierre.gastos) || 0;
				const neto = Number(cierre.neto ?? cierre.total) || 0;
				return {
					...cierre,
					cantidad: Number(cierre.cantidad) || 0,
					total,
					abonos,
					gastos,
					// Se deduce del neto guardado: total + abonos - gastos - conversiones.
					// Así funciona también con cierres anteriores a esta columna.
					conversiones: Math.max(0, total + abonos - gastos - neto),
					neto,
					detalle: Array.isArray(cierre.detalle) ? cierre.detalle : []
				};
			});
		};

		// Cierres automáticos (semanal y mensual): solo los consulta el
		// administrador. Si la tabla todavía no existe, la página sigue
		// funcionando sin la sección.
		const cargarPeriodos = async (): Promise<CierrePeriodo[]> => {
			if (puedeCerrar) return [];

			const consultarPeriodos = (columnas: string) =>
				locals.supabase
					.from('cierres_periodo')
					.select(columnas)
					.order('hasta', { ascending: false })
					.limit(60);

			let periodosResp = await consultarPeriodos(
				'id, tipo, desde, hasta, cierres, ventas, total, abonos, gastos, neto, detalle, creado_en'
			);
			if (periodosResp.error?.message.toLowerCase().includes('abonos')) {
				periodosResp = await consultarPeriodos(
					'id, tipo, desde, hasta, cierres, ventas, total, gastos, neto, detalle, creado_en'
				);
			}

			if (periodosResp.error) {
				// PGRST205 = la tabla no existe (script SQL pendiente).
				if (periodosResp.error.code !== 'PGRST205') throw new Error(periodosResp.error.message);
				return [];
			}

			return ((periodosResp.data ?? []) as unknown as CierrePeriodo[]).map((periodo) => {
				const total = Number(periodo.total) || 0;
				const abonos = Number(periodo.abonos) || 0;
				const gastos = Number(periodo.gastos) || 0;
				const neto = Number(periodo.neto ?? periodo.total) || 0;
				return {
					...periodo,
					cierres: Number(periodo.cierres) || 0,
					ventas: Number(periodo.ventas) || 0,
					total,
					abonos,
					gastos,
					conversiones: Math.max(0, total + abonos - gastos - neto),
					neto,
					detalle: Array.isArray(periodo.detalle) ? periodo.detalle : []
				};
			});
		};

		const cargarVentasAbiertas = async (): Promise<Venta[]> => {
			if (!puedeCerrar) return [];

			const { data: abiertasData, error: errorAbiertas } = await locals.supabase
				.from('ventas')
				.select('id, fecha, usuario_email, medio_pago, total, tasa_venta, total_ves')
				.is('cierre_id', null)
				.order('fecha', { ascending: false });

			if (errorAbiertas) throw new Error(errorAbiertas.message);

			const filas = (abiertasData ?? []) as Omit<Venta, 'items'>[];
			const ids = filas.map((venta) => venta.id);

			let items: VentaItem[] = [];
			if (ids.length > 0) {
				const { data, error } = await locals.supabase
					.from('venta_items')
					.select(
						'venta_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades'
					)
					.in('venta_id', ids);

				if (error) throw new Error(error.message);
				items = (data ?? []) as VentaItem[];
			}

			return filas.map((venta) => ({
				...venta,
				total: Number(venta.total) || 0,
				tasa_venta: Number(venta.tasa_venta) > 0 ? Number(venta.tasa_venta) : null,
				total_ves: Number(venta.total_ves) > 0 ? Number(venta.total_ves) : null,
				items: items.filter((item) => item.venta_id === venta.id)
			}));
		};

		// Todas las lecturas son independientes: se lanzan a la vez para no
		// pagar el viaje de ida y vuelta a Supabase una por una.
		const [
			historial,
			conversionesAbiertas,
			abonosAbiertos,
			periodos,
			salidasHistorial,
			ventas,
			salidasAbiertas
		] = await Promise.all([
			cargarHistorial(),
			listarConversionesAbiertas(locals.supabase).catch(() => [] as ConversionMoneda[]),
			puedeCerrar
				? listarAbonosAbiertos(locals.supabase).catch(() => [] as Abono[])
				: Promise.resolve([] as Abono[]),
			cargarPeriodos(),
			puedeCerrar
				? Promise.resolve([] as SalidaCaja[])
				: listarSalidas(locals.supabase, 100).catch(() => [] as SalidaCaja[]),
			cargarVentasAbiertas(),
			puedeCerrar
				? listarSalidasAbiertas(locals.supabase).catch(() => [] as SalidaCaja[])
				: Promise.resolve([] as SalidaCaja[])
		]);

		return {
			ventas,
			salidasAbiertas,
			conversionesAbiertas,
			abonosAbiertos,
			salidasHistorial,
			historial,
			periodos,
			puedeCerrar,
			fecha,
			orden,
			error: null
		};
	} catch (e) {
		return {
			ventas: [] as Venta[],
			salidasAbiertas: [] as SalidaCaja[],
			conversionesAbiertas: [] as ConversionMoneda[],
			abonosAbiertos: [] as Abono[],
			salidasHistorial: [] as SalidaCaja[],
			historial: [] as CierreCaja[],
			periodos: [] as CierrePeriodo[],
			puedeCerrar,
			fecha,
			orden,
			error: traducirError(e)
		};
	}
};

export const actions: Actions = {
	cerrar: async ({ locals }) => {
		if (locals.rol !== 'caja') {
			return fail(403, {
				exito: false,
				error: 'Solo el rol de caja puede cerrar la caja.'
			});
		}

		try {
			// La función calcula los totales, guarda el cierre y marca las
			// ventas como cerradas, todo en una sola transacción.
			const { data, error } = await locals.supabase.rpc('cerrar_caja');
			if (error) throw new Error(error.message);

			const cierre = data as CierreCaja;
			const total = Number(cierre.total) || 0;
			const abonos = Number(cierre.abonos) || 0;
			const gastos = Number(cierre.gastos) || 0;
			const conversiones = Number(cierre.conversiones) || 0;
			const neto = Number(cierre.neto ?? total + abonos) || 0;

			return {
				exito: true,
				cierre,
				mensaje: `Caja cerrada: ${cierre.cantidad} ${
					cierre.cantidad === 1 ? 'venta' : 'ventas'
				} por ${formatearMoneda(total)}${
					abonos > 0 ? `, más ${formatearMoneda(abonos)} en abonos` : ''
				}${gastos > 0 ? `, menos ${formatearMoneda(gastos)} en gastos en efectivo` : ''}${
					conversiones > 0
						? `, menos ${formatearMoneda(conversiones)} en cambio de bolívares a pesos`
						: ''
				}. Neto en caja: ${formatearMoneda(neto)}.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
