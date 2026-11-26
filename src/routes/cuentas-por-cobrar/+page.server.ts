import { fail, redirect } from '@sveltejs/kit';
import { numero } from '#lib/conversion.ts';
import {
	clienteValido,
	clientesConDeuda,
	completarNombres,
	listarAbonos,
	listarClientes,
	listarFiados,
	MEDIO_CREDITO,
	type Abono,
	type ClienteResumen,
	type Fiado
} from '#lib/creditos.ts';
import { formatearMoneda } from '#lib/formato.ts';
import { traducirError } from '#lib/productos.ts';
import { esMedioPago, MEDIOS_PAGO } from '#lib/ventas.ts';
import type { Actions, PageServerLoad } from './$types';

/**
 * Cuentas por cobrar: la caja registra clientes y abonos; el administrador
 * solo consulta las deudas y fija los límites de crédito.
 */
export const load: PageServerLoad = async ({ locals, url }) => {
	if (locals.rol !== 'administrador' && locals.rol !== 'caja') {
		redirect(303, '/');
	}

	const esAdmin = locals.rol === 'administrador';
	const pedido = (url.searchParams.get('cliente') ?? '').trim();
	const clienteSeleccionado = clienteValido(pedido) ? pedido : null;

	try {
		const [clientesBase, fiadosSinNombre, abonosSinNombre] = await Promise.all([
			listarClientes(locals.supabase),
			listarFiados(locals.supabase),
			listarAbonos(locals.supabase)
		]);

		const clientes = clientesConDeuda(clientesBase, fiadosSinNombre).sort(
			(a, b) => b.deuda - a.deuda || a.nombre.localeCompare(b.nombre, 'es')
		);
		const fiados = completarNombres(fiadosSinNombre, clientesBase);
		const abonos = completarNombres(abonosSinNombre, clientesBase);

		const totalDeuda = clientes.reduce((suma, cliente) => suma + cliente.deuda, 0);
		const totalAbonado = abonos.reduce((suma, abono) => suma + abono.monto, 0);
		const conDeuda = clientes.filter((cliente) => cliente.deuda > 0).length;

		return {
			esAdmin,
			clientes,
			fiados,
			abonos,
			clienteSeleccionado,
			totalDeuda,
			totalAbonado,
			conDeuda,
			mediosPago: MEDIOS_PAGO,
			error: null
		};
	} catch (e) {
		return {
			esAdmin,
			clientes: [] as ClienteResumen[],
			fiados: [] as Fiado[],
			abonos: [] as Abono[],
			clienteSeleccionado,
			totalDeuda: 0,
			totalAbonado: 0,
			conDeuda: 0,
			mediosPago: MEDIOS_PAGO,
			error: traducirError(e)
		};
	}
};

export const actions: Actions = {
	/** Alta directa desde el panel (solo caja). */
	crear_cliente: async ({ request, locals }) => {
		if (locals.rol !== 'caja') {
			return fail(403, { exito: false, error: 'Solo la caja puede crear clientes.' });
		}

		const datos = await request.formData();
		const nombre = String(datos.get('nombre') ?? '')
			.trim()
			.slice(0, 120);
		const cedula = String(datos.get('cedula') ?? '')
			.trim()
			.slice(0, 40);

		if (!nombre) {
			return fail(400, { exito: false, error: 'Ingresá el nombre del cliente.' });
		}

		try {
			const { error } = await locals.supabase.rpc('crear_cliente', {
				p_nombre: nombre,
				p_cedula: cedula || null
			});
			if (error) throw new Error(error.message);
			return {
				exito: true,
				mensaje: `Cliente «${nombre}» agregado. El administrador puede asignarle un límite de crédito.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	/** Cambia el límite y el estado de un cliente (solo administrador). */
	guardar_cliente: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede cambiar límites de crédito.'
			});
		}

		const datos = await request.formData();
		const clienteId = String(datos.get('cliente_id') ?? '').trim();
		const textoLimite = String(datos.get('limite_credito') ?? '').trim();
		const activo = datos.get('activo') !== null;

		if (!clienteValido(clienteId)) {
			return fail(400, { exito: false, error: 'Elegí un cliente válido.' });
		}

		const limite = textoLimite === '' ? null : numero(textoLimite);
		if (limite !== null && (!Number.isFinite(limite) || limite < 0)) {
			return fail(400, {
				exito: false,
				error: 'El límite debe ser un número mayor o igual a 0 (o dejarlo vacío).'
			});
		}

		try {
			const { error } = await locals.supabase.rpc('actualizar_cliente', {
				p_cliente_id: clienteId,
				p_limite_credito: limite,
				p_activo: activo
			});
			if (error) throw new Error(error.message);
			return {
				exito: true,
				mensaje: `Cliente actualizado: ${limite === null ? 'sin límite de crédito' : `límite ${formatearMoneda(limite)}`}.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	/** Abono a la deuda: solo lo registra la caja. */
	abonar: async ({ request, locals }) => {
		if (locals.rol !== 'caja') {
			return fail(403, { exito: false, error: 'Solo la caja puede registrar abonos.' });
		}

		const datos = await request.formData();
		const clienteId = String(datos.get('cliente_id') ?? '').trim();
		const monto = numero(String(datos.get('monto') ?? ''));
		const medio = String(datos.get('medio_pago') ?? 'efectivo').trim();
		const nota = String(datos.get('nota') ?? '')
			.trim()
			.slice(0, 200);

		if (!clienteValido(clienteId)) {
			return fail(400, { exito: false, error: 'Elegí el cliente que abona.' });
		}
		if (!Number.isFinite(monto) || monto <= 0) {
			return fail(400, { exito: false, error: 'Ingresá un monto mayor a 0.' });
		}
		if (!esMedioPago(medio) || medio === MEDIO_CREDITO) {
			return fail(400, { exito: false, error: 'Elegí un medio de pago válido para el abono.' });
		}

		try {
			const { data, error } = await locals.supabase.rpc('registrar_abono', {
				p_cliente_id: clienteId,
				p_monto: monto,
				p_medio_pago: medio,
				p_nota: nota
			});
			if (error) throw new Error(error.message);

			const resultado = data as {
				cliente_nombre?: string;
				monto?: number;
				saldo?: number;
			} | null;
			return {
				exito: true,
				mensaje: `Abono de ${formatearMoneda(Number(resultado?.monto ?? monto))} registrado a ${
					resultado?.cliente_nombre ?? 'del cliente'
				}. Deuda restante: ${formatearMoneda(Number(resultado?.saldo ?? 0))}.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
