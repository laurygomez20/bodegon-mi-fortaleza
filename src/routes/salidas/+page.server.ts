import { fail, redirect } from '@sveltejs/kit';
import { almacenCentral, esUuid, listarAlmacenes, productosConStock } from '#lib/almacenes.ts';
import { formatearMoneda } from '#lib/formato.ts';
import { traducirError, type Producto } from '#lib/productos.ts';
import {
	esTipoSalida,
	leerItemsConsumo,
	listarSalidas,
	listarSalidasAbiertas,
	type SalidaCaja
} from '#lib/salidas.ts';
import { esMedioPagoSalida } from '#lib/ventas.ts';
import type { Actions, PageServerLoad } from './$types';

export const load: PageServerLoad = async ({ locals, url }) => {
	// La caja registra salidas; el administrador solo consulta el historial
	// completo con las notas de cada movimiento.
	const puedeRegistrar = locals.rol === 'caja';
	if (!puedeRegistrar && locals.rol !== 'administrador') {
		redirect(303, '/');
	}

	try {
		const [salidas, almacenes] = await Promise.all([
			listarSalidas(locals.supabase, 100).catch(() => [] as SalidaCaja[]),
			listarAlmacenes(locals.supabase).catch(() => [])
		]);

		if (!puedeRegistrar) {
			return {
				productos: [] as Producto[],
				salidas,
				salidasAbiertas: [] as SalidaCaja[],
				almacenes,
				almacenActual: null,
				puedeRegistrar,
				error: null
			};
		}

		const central = almacenCentral(almacenes);
		const pedido = url.searchParams.get('almacen');
		const almacenActual =
			almacenes.find((almacen) => almacen.id === pedido) ?? central ?? almacenes[0] ?? null;

		if (!almacenActual) {
			return {
				productos: [] as Producto[],
				salidas,
				salidasAbiertas: [] as SalidaCaja[],
				almacenes,
				almacenActual: null,
				puedeRegistrar,
				error: 'No hay almacenes configurados. Ejecutá supabase/correcciones.sql.'
			};
		}

		// Solo se ofrecen productos con stock en el almacén elegido. El historial
		// es opcional: si falta la tabla, la página sigue funcionando.
		const [productos, salidasAbiertas] = await Promise.all([
			productosConStock(almacenActual, locals.supabase),
			listarSalidasAbiertas(locals.supabase).catch(() => [] as SalidaCaja[])
		]);

		return {
			productos,
			salidas,
			salidasAbiertas,
			almacenes,
			almacenActual,
			puedeRegistrar,
			error: null
		};
	} catch (e) {
		return {
			productos: [] as Producto[],
			salidas: [] as SalidaCaja[],
			salidasAbiertas: [] as SalidaCaja[],
			almacenes: [],
			almacenActual: null,
			puedeRegistrar,
			error: traducirError(e)
		};
	}
};

/**
 * Salidas de caja (solo rol caja).
 *
 * La cajera registra gastos del local o productos que retiraron los dueños o
 * el personal. La función SQL valida el rol, exige la nota y descuenta el
 * stock en una sola transacción.
 */
export const actions: Actions = {
	registrar: async ({ request, locals }) => {
		if (locals.rol !== 'caja') {
			return fail(403, { exito: false, error: 'Solo el rol de caja puede registrar salidas.' });
		}

		const datos = await request.formData();
		const tipo = String(datos.get('tipo') ?? '').trim();
		const nota = String(datos.get('nota') ?? '').trim();

		if (!esTipoSalida(tipo)) {
			return fail(400, {
				exito: false,
				error: 'Elegí si es un gasto del local o un consumo interno.'
			});
		}
		if (!nota) {
			return fail(400, {
				exito: false,
				error: 'Escribí una nota: quién retiró el producto o qué pago o gasto se hizo.'
			});
		}

		try {
			if (tipo === 'gasto') {
				const montoTexto = String(datos.get('monto') ?? '').trim();
				const medio = String(datos.get('medio') ?? '').trim();
				const monto = Number(montoTexto);

				if (montoTexto === '' || !Number.isFinite(monto) || monto <= 0) {
					return fail(400, { exito: false, error: 'El monto del gasto debe ser mayor a 0.' });
				}
				if (!esMedioPagoSalida(medio)) {
					return fail(400, { exito: false, error: 'Elegí un medio de pago válido.' });
				}

				const { data, error } = await locals.supabase.rpc('registrar_salida_caja', {
					p_tipo: 'gasto',
					p_nota: nota,
					p_monto: monto,
					p_medio: medio
				});
				if (error) throw new Error(error.message);

				const salida = data as { monto: number } | null;
				return {
					exito: true,
					mensaje: `Gasto registrado por ${formatearMoneda(Number(salida?.monto ?? monto))}: «${nota}».`
				};
			}

			const almacen = String(datos.get('almacen') ?? '').trim();
			const { items, error: errorItems } = leerItemsConsumo(String(datos.get('items') ?? ''));

			if (!esUuid(almacen)) {
				return fail(400, { exito: false, error: 'Elegí el almacén del que se retiró.' });
			}
			if (errorItems || !items) {
				return fail(400, { exito: false, error: errorItems ?? 'Revisá el consumo interno.' });
			}

			// La función SQL valida el stock y descuenta todos los productos o
			// ninguno, en una sola transacción.
			const { data, error } = await locals.supabase.rpc('registrar_consumo_interno', {
				p_almacen: almacen,
				p_items: items,
				p_nota: nota
			});
			if (error) throw new Error(error.message);

			const salida = data as {
				items: { nombre_producto: string; unidades: number }[];
				unidades: number;
			} | null;

			const detalle = (salida?.items ?? [])
				.map(
					(item) =>
						`${Number(item.unidades) || 0} ${
							Number(item.unidades) === 1 ? 'unidad' : 'unidades'
						} de «${item.nombre_producto}»`
				)
				.join(', ');
			const unidades = Number(salida?.unidades ?? 0);

			return {
				exito: true,
				mensaje: `Consumo interno registrado: ${detalle || `${unidades} unidades`}. El stock ya se descontó.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
