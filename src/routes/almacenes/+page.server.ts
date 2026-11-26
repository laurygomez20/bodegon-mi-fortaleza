import { fail } from '@sveltejs/kit';
import {
	almacenCentral,
	esUuid,
	listarAlmacenes,
	listarExistencias,
	puestos,
	type Almacen,
	type Existencia
} from '#lib/almacenes.ts';
import { listarProductos, traducirError, type Producto } from '#lib/productos.ts';
import { leerItemsVenta } from '#lib/ventas.ts';
import type { Actions, PageServerLoad } from './$types';

interface TransferenciaItem {
	nombre: string;
	cantidad: number;
	presentacion: string;
	unidades: number;
}

interface Transferencia {
	id: number;
	fecha: string;
	usuario_email: string | null;
	origen: string;
	destino: string;
	tipo: string;
	total_unidades: number;
	nota: string | null;
	items: TransferenciaItem[];
}

interface FilaTransferencia {
	id: number;
	fecha: string;
	usuario_email: string | null;
	origen_id: string | null;
	destino_id: string | null;
	tipo: string;
	total_unidades: number;
	nota: string | null;
}

interface FilaItem {
	transferencia_id: number;
	nombre: string;
	cantidad: number;
	presentacion: string;
	unidades: number;
}

export const load: PageServerLoad = async ({ locals }) => {
	try {
		const [almacenes, productos, existencias, transferenciasResp] = await Promise.all([
			listarAlmacenes(locals.supabase),
			listarProductos(locals.supabase),
			listarExistencias(locals.supabase),
			locals.supabase
				.from('transferencias')
				.select('id, fecha, usuario_email, origen_id, destino_id, tipo, total_unidades, nota')
				.order('fecha', { ascending: false })
				.limit(30)
		]);

		const { data: transferencias, error: errorTransferencias } = transferenciasResp;
		if (errorTransferencias) throw new Error(errorTransferencias.message);

		const filas = (transferencias ?? []) as FilaTransferencia[];
		const ids = filas.map((fila) => fila.id);
		const itemsPorTransferencia = new Map<number, TransferenciaItem[]>();

		if (ids.length > 0) {
			const { data: items, error: errorItems } = await locals.supabase
				.from('transferencia_items')
				.select('transferencia_id, nombre, cantidad, presentacion, unidades')
				.in('transferencia_id', ids)
				.order('id');

			if (errorItems) throw new Error(errorItems.message);

			for (const item of (items ?? []) as FilaItem[]) {
				const lista = itemsPorTransferencia.get(item.transferencia_id) ?? [];
				lista.push({
					nombre: item.nombre,
					cantidad: Number(item.cantidad) || 0,
					presentacion: item.presentacion,
					unidades: Number(item.unidades) || 1
				});
				itemsPorTransferencia.set(item.transferencia_id, lista);
			}
		}

		const nombreAlmacen = new Map(almacenes.map((almacen) => [almacen.id, almacen.nombre]));

		const historial: Transferencia[] = filas.map((fila) => ({
			id: fila.id,
			fecha: fila.fecha,
			usuario_email: fila.usuario_email,
			origen: (fila.origen_id && nombreAlmacen.get(fila.origen_id)) || '—',
			destino: (fila.destino_id && nombreAlmacen.get(fila.destino_id)) || '—',
			tipo: fila.tipo,
			total_unidades: Number(fila.total_unidades) || 0,
			nota: fila.nota,
			items: itemsPorTransferencia.get(fila.id) ?? []
		}));

		return { almacenes, productos, existencias, historial, error: null };
	} catch (e) {
		return {
			almacenes: [] as Almacen[],
			productos: [] as Producto[],
			existencias: [] as Existencia[],
			historial: [] as Transferencia[],
			error: traducirError(e)
		};
	}
};

/**
 * Movimientos de stock entre la sede principal y los puestos ambulantes.
 *
 * Solo un administrador puede mover stock. El navegador manda el puesto y las
 * líneas; el servidor deduce el origen y el destino según el tipo y deja que
 * la función SQL `transferir_stock` valide y mueva todo en una transacción.
 */
export const actions: Actions = {
	transferir: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede mover stock entre almacenes.'
			});
		}

		const datos = await request.formData();
		const tipo = String(datos.get('tipo') ?? '').trim();
		const puestoId = String(datos.get('almacen') ?? '').trim();
		const nota = String(datos.get('nota') ?? '').trim();
		const { items, error } = leerItemsVenta(String(datos.get('items') ?? ''));

		if (tipo !== 'salida' && tipo !== 'devolucion') {
			return fail(400, {
				exito: false,
				error: 'Elegí si es una salida a un puesto o una devolución de sobrantes.'
			});
		}
		if (!esUuid(puestoId)) {
			return fail(400, { exito: false, error: 'Elegí el puesto ambulante.' });
		}
		if (error || !items) {
			return fail(400, { exito: false, error: error ?? 'Revisá los productos del movimiento.' });
		}

		try {
			const almacenes = await listarAlmacenes(locals.supabase);
			const central = almacenCentral(almacenes);
			const puesto = puestos(almacenes).find((almacen) => almacen.id === puestoId);

			if (!central) {
				return fail(400, {
					exito: false,
					error: 'No hay un almacén principal configurado. Ejecutá supabase/correcciones.sql.'
				});
			}
			if (!puesto) {
				return fail(400, { exito: false, error: 'El puesto elegido no existe o está inactivo.' });
			}

			const origen = tipo === 'salida' ? central.id : puesto.id;
			const destino = tipo === 'salida' ? puesto.id : central.id;

			const { data, error: errorRpc } = await locals.supabase.rpc('transferir_stock', {
				items,
				origen,
				destino,
				nota
			});
			if (errorRpc) throw new Error(errorRpc.message);

			const resultado = data as { transferencia_id: number; unidades: number } | null;
			if (!resultado) {
				return fail(500, { exito: false, error: 'No se pudo registrar el movimiento.' });
			}

			const unidades = Number(resultado.unidades) || 0;
			const detalle =
				tipo === 'salida'
					? `Salida #${resultado.transferencia_id}: ${unidades} unidades enviadas a «${puesto.nombre}».`
					: `Devolución #${resultado.transferencia_id}: ${unidades} unidades devueltas a «${central.nombre}».`;

			return { exito: true, mensaje: detalle };
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
