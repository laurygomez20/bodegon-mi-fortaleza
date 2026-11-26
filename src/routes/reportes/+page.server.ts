import { redirect } from '@sveltejs/kit';
import { inicioDelDia, UN_DIA_MS } from '#lib/formato.ts';
import { traducirError } from '#lib/productos.ts';
import {
	resumirVentas,
	type FilaResumen,
	type ResumenVentas,
	type Venta,
	type VentaItem
} from '#lib/ventas.ts';
import type { PageServerLoad } from './$types';

type Periodo = 'dia' | 'semana' | 'mes';

const DIAS_POR_PERIODO: Record<Periodo, number> = { dia: 1, semana: 7, mes: 30 };

const ETIQUETAS: Record<Periodo, string> = {
	dia: 'Hoy',
	semana: 'Últimos 7 días',
	mes: 'Últimos 30 días'
};

const RESUMEN_VACIO: ResumenVentas = { total: 0, cantidad: 0, porMedio: {} };

function normalizarPeriodo(valor: string | null): Periodo {
	return valor === 'semana' || valor === 'mes' ? valor : 'dia';
}

export const load: PageServerLoad = async ({ locals, url }) => {
	if (locals.rol !== 'administrador') {
		redirect(303, '/');
	}

	const periodo = normalizarPeriodo(url.searchParams.get('periodo'));

	// Los cortes se calculan con la zona horaria del comercio (Venezuela)
	const ahora = new Date();
	const hoyDesde = inicioDelDia(ahora);
	const hoyHasta = new Date(hoyDesde.getTime() + UN_DIA_MS);
	const desde = new Date(hoyHasta.getTime() - DIAS_POR_PERIODO[periodo] * UN_DIA_MS);

	try {
		// Cuando el periodo es "día", el rango y "hoy" son exactamente el
		// mismo intervalo: se reutiliza una sola promesa en vez de llamar dos
		// veces al mismo RPC.
		const esHoy = periodo === 'dia';
		const consultarResumen = (desde: Date) =>
			locals.supabase.rpc('resumen_ventas', {
				desde: desde.toISOString(),
				hasta: hoyHasta.toISOString()
			});

		const promesaHoy = consultarResumen(hoyDesde);
		const promesaRango = esHoy ? promesaHoy : consultarResumen(desde);

		const [hoy, rango, ventasResp] = await Promise.all([
			promesaHoy,
			promesaRango,
			locals.supabase
				.from('ventas')
				.select('id, fecha, usuario_email, medio_pago, total, tasa_venta, total_ves')
				.gte('fecha', desde.toISOString())
				.lt('fecha', hoyHasta.toISOString())
				.order('fecha', { ascending: false })
				.limit(200)
		]);

		if (hoy.error) throw new Error(hoy.error.message);
		if (rango.error) throw new Error(rango.error.message);
		if (ventasResp.error) throw new Error(ventasResp.error.message);

		const filas = (ventasResp.data ?? []) as Omit<Venta, 'items'>[];
		const ids = filas.map((venta) => venta.id);

		let items: VentaItem[] = [];
		if (ids.length > 0) {
			const { data, error } = await locals.supabase
				.from('venta_items')
				.select('venta_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades')
				.in('venta_id', ids);

			if (error) throw new Error(error.message);
			items = (data ?? []) as VentaItem[];
		}

		const ventas: Venta[] = filas.map((venta) => ({
			...venta,
			total: Number(venta.total) || 0,
			tasa_venta: Number(venta.tasa_venta) > 0 ? Number(venta.tasa_venta) : null,
			total_ves: Number(venta.total_ves) > 0 ? Number(venta.total_ves) : null,
			items: items.filter((item) => item.venta_id === venta.id)
		}));

		return {
			error: null,
			periodo,
			etiquetaPeriodo: ETIQUETAS[periodo],
			resumenHoy: resumirVentas(hoy.data as FilaResumen[] | null),
			resumenPeriodo: resumirVentas(rango.data as FilaResumen[] | null),
			ventas,
			fechaCorte: hoyDesde.toISOString(),
			desde: desde.toISOString(),
			hasta: hoyHasta.toISOString()
		};
	} catch (e) {
		return {
			error: traducirError(e),
			periodo,
			etiquetaPeriodo: ETIQUETAS[periodo],
			resumenHoy: RESUMEN_VACIO,
			resumenPeriodo: RESUMEN_VACIO,
			ventas: [] as Venta[],
			fechaCorte: hoyDesde.toISOString(),
			desde: desde.toISOString(),
			hasta: hoyHasta.toISOString()
		};
	}
};
