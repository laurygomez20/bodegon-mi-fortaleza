import { fail, redirect } from '@sveltejs/kit';
import {
	calcularCop,
	listarConversiones,
	numero,
	obtenerTasaCambio,
	obtenerTasaVenta,
	type ConversionMoneda,
	type TasaVenta
} from '#lib/conversion.ts';
import { fechaLocal, formatearBolivares, formatearMoneda, formatearTasa } from '#lib/formato.ts';
import { traducirError } from '#lib/productos.ts';
import type { Actions, PageServerLoad } from './$types';

export const load: PageServerLoad = async ({ locals }) => {
	// La caja registra los cambios; el administrador solo carga las tasas y
	// revisa el registro de lo que se cambió durante el día.
	if (locals.rol !== 'administrador' && locals.rol !== 'caja') {
		redirect(303, '/');
	}

	const esAdmin = locals.rol === 'administrador';
	const fechaHoy = fechaLocal(new Date());

	try {
		// La tasa de ventas es independiente de la de cambio. Si todavía no se
		// ejecutó la migración, la página sigue funcionando sin ella.
		const [tasa, tasaVenta, conversiones] = await Promise.all([
			obtenerTasaCambio(locals.supabase, fechaHoy),
			obtenerTasaVenta(locals.supabase, fechaHoy).catch(() => null as TasaVenta | null),
			listarConversiones(locals.supabase, 100, fechaHoy).catch(() => [] as ConversionMoneda[])
		]);

		return { esAdmin, fechaHoy, tasa, tasaVenta, conversiones, error: null };
	} catch (e) {
		return {
			esAdmin,
			fechaHoy,
			tasa: null,
			tasaVenta: null,
			conversiones: [] as ConversionMoneda[],
			error: traducirError(e)
		};
	}
};

export const actions: Actions = {
	/** Carga o reemplaza la tasa del día (solo administrador). */
	guardar_tasa: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede cargar la tasa de cambio.'
			});
		}

		const datos = await request.formData();
		const texto = String(datos.get('tasa') ?? '').trim();
		const tasa = numero(texto);

		if (texto === '' || !Number.isFinite(tasa) || tasa <= 0) {
			return fail(400, {
				exito: false,
				error: 'La tasa debe ser un número mayor a 0 (COP por bolívar).'
			});
		}

		try {
			const { data, error } = await locals.supabase.rpc('guardar_tasa_cambio', {
				p_tasa: tasa,
				p_fecha: fechaLocal(new Date())
			});
			if (error) throw new Error(error.message);

			const resultado = data as { tasa?: number } | null;
			return {
				exito: true,
				mensaje: `Tasa del día guardada: ${formatearTasa(Number(resultado?.tasa ?? tasa))} COP por bolívar.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	/** Carga o reemplaza la tasa de ventas del día (solo administrador). */
	guardar_tasa_venta: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede cargar la tasa de ventas.'
			});
		}

		const datos = await request.formData();
		const texto = String(datos.get('tasa_venta') ?? '').trim();
		const tasa = numero(texto);

		if (texto === '' || !Number.isFinite(tasa) || tasa <= 0) {
			return fail(400, {
				exito: false,
				error: 'La tasa de ventas debe ser un número mayor a 0 (COP por bolívar).'
			});
		}

		try {
			const { data, error } = await locals.supabase.rpc('guardar_tasa_venta', {
				p_tasa: tasa,
				p_fecha: fechaLocal(new Date())
			});
			if (error) throw new Error(error.message);

			const resultado = data as { tasa?: number } | null;
			return {
				exito: true,
				mensaje: `Tasa de ventas del día guardada: ${formatearTasa(Number(resultado?.tasa ?? tasa))} COP por bolívar. Se usará al facturar con tarjeta, transferencia o pago móvil.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	/** Registra una conversión VES → COP usando la tasa vigente en la base (solo caja). */
	registrar: async ({ request, locals }) => {
		if (locals.rol !== 'caja') {
			return fail(403, {
				exito: false,
				error: 'Solo la caja puede registrar conversiones.'
			});
		}

		const datos = await request.formData();
		const montoTexto = String(datos.get('monto_ves') ?? '').trim();
		const montoVes = numero(montoTexto);

		if (montoTexto === '' || !Number.isFinite(montoVes) || montoVes <= 0) {
			return fail(400, { exito: false, error: 'Ingresá un monto en bolívares mayor a 0.' });
		}

		try {
			const { data, error } = await locals.supabase.rpc('registrar_conversion', {
				p_monto_ves: montoVes
			});
			if (error) throw new Error(error.message);

			const resultado = data as { monto_ves?: number; tasa?: number; monto_cop?: number } | null;
			const ves = Number(resultado?.monto_ves ?? montoVes);
			const tasa = Number(resultado?.tasa ?? 0);
			const cop = Number(resultado?.monto_cop ?? calcularCop(ves, tasa));

			return {
				exito: true,
				mensaje: `Conversión registrada: ${formatearBolivares(ves)} → ${formatearMoneda(cop)} a ${formatearTasa(tasa)} COP por bolívar. Se descuenta al cerrar la caja.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
