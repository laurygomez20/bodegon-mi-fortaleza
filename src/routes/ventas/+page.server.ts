import { fail, redirect } from '@sveltejs/kit';
import { almacenCentral, esUuid, listarAlmacenes, productosConStock } from '#lib/almacenes.ts';
import { clienteValido, listarClientes, MEDIO_CREDITO, type Cliente } from '#lib/creditos.ts';
import { obtenerTasaVenta, type TasaVenta } from '#lib/conversion.ts';
import { facturaDeFiado, facturaDeVenta } from '#lib/facturacion.ts';
import { fechaLocal, formatearBolivares, formatearMoneda } from '#lib/formato.ts';
import { listarPreciosMayor, type PrecioMayor } from '#lib/precios-mayor.ts';
import { traducirError, type Producto } from '#lib/productos.ts';
import { esMedioPago, leerItemsVenta, medioConTasa } from '#lib/ventas.ts';
import type { Actions, PageServerLoad } from './$types';

export const load: PageServerLoad = async ({ locals, url }) => {
	if (locals.rol !== 'caja') {
		redirect(303, '/');
	}

	try {
		// Estas cuatro lecturas no dependen entre sí: se lanzan juntas para
		// reducir el tiempo de carga al entrar a Ventas.
		const [tasaVenta, almacenes, clientesResult, preciosMayor] = await Promise.all([
			obtenerTasaVenta(locals.supabase, fechaLocal(new Date())).catch(
				() => null as TasaVenta | null
			),
			listarAlmacenes(locals.supabase),
			listarClientes(locals.supabase)
				.then((clientes) => ({ clientes, error: null as string | null }))
				.catch((e) => ({ clientes: [] as Cliente[], error: traducirError(e) })),
			listarPreciosMayor(locals.supabase).catch(() => [] as PrecioMayor[])
		]);
		const { clientes, error: clientesError } = clientesResult;

		const central = almacenCentral(almacenes);
		const pedido = url.searchParams.get('almacen');
		const almacenActual =
			almacenes.find((almacen) => almacen.id === pedido) ?? central ?? almacenes[0] ?? null;

		if (!almacenActual) {
			return {
				productos: [] as Producto[],
				preciosMayor,
				almacenes,
				almacenActual: null,
				tasaVenta,
				clientes,
				clientesError,
				error: 'No hay almacenes configurados. Ejecutá supabase/correcciones.sql.'
			};
		}

		// Solo se ofrecen productos con stock en el almacén elegido.
		const productos = await productosConStock(almacenActual, locals.supabase);
		return {
			productos,
			preciosMayor,
			almacenes,
			almacenActual,
			tasaVenta,
			clientes,
			clientesError,
			error: null
		};
	} catch (e) {
		return {
			productos: [] as Producto[],
			preciosMayor: [] as PrecioMayor[],
			almacenes: [],
			almacenActual: null,
			tasaVenta: null,
			clientes: [] as Cliente[],
			clientesError: null,
			error: traducirError(e)
		};
	}
};

export const actions: Actions = {
	registrar: async ({ request, locals }) => {
		if (locals.rol !== 'caja') {
			return fail(403, { exito: false, error: 'Solo el rol de caja puede registrar ventas.' });
		}

		const datos = await request.formData();
		const medio = String(datos.get('medio') ?? '');
		const almacen = String(datos.get('almacen') ?? '').trim();
		const clienteNombre = String(datos.get('cliente_nombre') ?? '')
			.trim()
			.slice(0, 120);
		const clienteCedula = String(datos.get('cliente_cedula') ?? '')
			.trim()
			.slice(0, 40);
		const clienteId = String(datos.get('cliente_id') ?? '').trim();
		const fiadoNombre = String(datos.get('fiado_cliente_nombre') ?? '')
			.trim()
			.slice(0, 120);
		const fiadoCedula = String(datos.get('fiado_cliente_cedula') ?? '')
			.trim()
			.slice(0, 40);
		const fiadoNota = String(datos.get('fiado_nota') ?? '')
			.trim()
			.slice(0, 200);
		const { items, error } = leerItemsVenta(String(datos.get('items') ?? ''));

		if (!esUuid(almacen)) {
			return fail(400, { exito: false, error: 'Elegí el almacén desde el que vendés.' });
		}
		if (!esMedioPago(medio)) {
			return fail(400, { exito: false, error: 'Elegí un medio de pago válido.' });
		}
		if (error || !items) {
			return fail(400, { exito: false, error: error ?? 'Revisá el carrito.' });
		}

		try {
			// Crédito / fiado: nunca se escribe en `ventas`. La misma función
			// descuenta el stock y deja el saldo como deuda del cliente.
			if (medio === MEDIO_CREDITO) {
				let idCliente = clienteId;

				if (!clienteValido(idCliente)) {
					if (!fiadoNombre) {
						return fail(400, {
							exito: false,
							error: 'Para fiar tenés que elegir un cliente o ingresar uno nuevo.'
						});
					}

					const { data: clienteCreado, error: errorCliente } = await locals.supabase.rpc(
						'crear_cliente',
						{ p_nombre: fiadoNombre, p_cedula: fiadoCedula || null }
					);
					if (errorCliente) throw new Error(errorCliente.message);
					idCliente = String((clienteCreado as { cliente_id?: string } | null)?.cliente_id ?? '');
					if (!clienteValido(idCliente)) {
						return fail(500, { exito: false, error: 'No se pudo crear el cliente.' });
					}
				}

				const { data, error: errorRpc } = await locals.supabase.rpc('registrar_fiado', {
					p_items: items,
					p_cliente_id: idCliente,
					p_almacen: almacen,
					p_nota: fiadoNota
				});
				if (errorRpc) throw new Error(errorRpc.message);

				const resultado = data as {
					fiado_id: number;
					cliente_nombre: string;
					total: number;
					saldo: number;
				} | null;
				if (!resultado) {
					return fail(500, { exito: false, error: 'No se pudo registrar el fiado.' });
				}

				const total = Number(resultado.total) || 0;
				const factura = await facturaDeFiado(
					locals.supabase,
					resultado.fiado_id,
					locals.usuario?.email ?? null
				);

				return {
					exito: true,
					esFiado: true,
					mensaje: `Fiado #${resultado.fiado_id} registrado por ${formatearMoneda(
						total
					)} a nombre de ${resultado.cliente_nombre}. El stock ya se descontó y quedó como deuda del cliente.`,
					factura,
					aviso:
						factura.items.length === 0
							? 'El fiado se registró, pero no se pudo cargar el detalle en el comprobante.'
							: null
				};
			}

			// La función SQL valida el stock del almacén y descuenta todo o nada
			const { data, error: errorRpc } = await locals.supabase.rpc('registrar_venta', {
				items,
				medio,
				almacen,
				cliente_nombre: clienteNombre,
				cliente_cedula: clienteCedula
			});
			if (errorRpc) throw new Error(errorRpc.message);

			const resultado = data as { venta_id: number; total: number } | null;
			if (!resultado) {
				return fail(500, { exito: false, error: 'No se pudo registrar la venta.' });
			}

			const total = Number(resultado.total) || 0;
			const factura = await facturaDeVenta(
				locals.supabase,
				resultado.venta_id,
				medio,
				almacen,
				locals.usuario?.email ?? null
			);

			let aviso: string | null = null;
			if (factura.items.length === 0) {
				aviso =
					'La venta se registró, pero no se pudo cargar el detalle de los productos en el recibo.';
			} else if (medioConTasa(medio) && factura.tasa_venta === null) {
				aviso =
					'No hay tasa de ventas cargada para hoy: el recibo muestra solo el total en pesos. ' +
					'Pedile al administrador que la cargue en Cambio de moneda.';
			}

			const equivalente =
				factura.total_ves !== null ? ` (${formatearBolivares(factura.total_ves)})` : '';

			return {
				exito: true,
				mensaje: `Venta #${resultado.venta_id} registrada por ${formatearMoneda(total)}${equivalente}.`,
				factura,
				aviso
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
