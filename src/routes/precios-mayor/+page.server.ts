import { fail, redirect } from '@sveltejs/kit';
import { esUuid } from '#lib/almacenes.ts';
import { formatearMoneda } from '#lib/formato.ts';
import {
	actualizarPrecioMayor,
	crearPrecioMayor,
	eliminarPrecioMayor,
	esPresentacionMayor,
	listarPreciosMayor,
	type PrecioMayor
} from '#lib/precios-mayor.ts';
import { listarProductos, traducirError, type Producto } from '#lib/productos.ts';
import type { Actions, PageServerLoad } from './$types';

export const load: PageServerLoad = async ({ locals }) => {
	if (locals.rol !== 'administrador' && locals.rol !== 'caja') {
		redirect(303, '/');
	}

	try {
		// El administrador administra los precios; el cajero solo los consulta.
		// En ambos casos se necesitan los nombres de los productos.
		const [productos, preciosMayor] = await Promise.all([
			listarProductos(locals.supabase),
			listarPreciosMayor(locals.supabase)
		]);
		return { productos, preciosMayor, errorPrecios: null };
	} catch (e) {
		return {
			productos: [] as Producto[],
			preciosMayor: [] as PrecioMayor[],
			errorPrecios: traducirError(e)
		};
	}
};

/**
 * Precios al mayor (solo administradores).
 *
 * Cada fila guarda un producto, la presentación (bulto, caja o bandeja), las
 * unidades que trae y el precio total de esa presentación. En Ventas se
 * ofrecen como opciones aparte, con su propio precio.
 */
export const actions: Actions = {
	crear_precio_mayor: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede cargar precios al mayor.'
			});
		}

		const datos = await request.formData();
		const productoId = String(datos.get('producto_id') ?? '').trim();
		const presentacion = String(datos.get('presentacion') ?? '').trim();
		const unidadesTexto = String(datos.get('unidades') ?? '').trim();
		const precioTexto = String(datos.get('precio') ?? '').trim();
		const unidades = Number(unidadesTexto);
		const precio = Number(precioTexto);

		if (!esUuid(productoId)) {
			return fail(400, { exito: false, error: 'Elegí el producto.' });
		}
		if (!esPresentacionMayor(presentacion)) {
			return fail(400, { exito: false, error: 'Elegí bulto, caja o bandeja.' });
		}
		if (unidadesTexto === '' || !Number.isInteger(unidades) || unidades <= 0) {
			return fail(400, {
				exito: false,
				error: 'Las unidades de la presentación deben ser un entero mayor a 0.'
			});
		}
		if (precioTexto === '' || Number.isNaN(precio) || precio < 0 || !Number.isInteger(precio)) {
			return fail(400, {
				exito: false,
				error: 'El precio al mayor debe ser un número entero de pesos (sin centavos).'
			});
		}

		try {
			const { data: producto } = await locals.supabase
				.from('productos')
				.select('id, nombre')
				.eq('id', productoId)
				.maybeSingle();

			if (!producto) {
				return fail(404, { exito: false, error: 'El producto elegido no existe.' });
			}

			const creado = await crearPrecioMayor(
				{ producto_id: productoId, presentacion, unidades, precio },
				locals.supabase
			);

			return {
				exito: true,
				mensaje: `Precio al mayor de «${producto.nombre}» agregado: ${creado.unidades} unidades por ${formatearMoneda(creado.precio)}.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	editar_precio_mayor: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede editar precios al mayor.'
			});
		}

		const datos = await request.formData();
		const id = String(datos.get('id') ?? '').trim();
		const productoId = String(datos.get('producto_id') ?? '').trim();
		const presentacion = String(datos.get('presentacion') ?? '').trim();
		const unidadesTexto = String(datos.get('unidades') ?? '').trim();
		const precioTexto = String(datos.get('precio') ?? '').trim();
		const unidades = Number(unidadesTexto);
		const precio = Number(precioTexto);

		if (!esUuid(id)) {
			return fail(400, { exito: false, error: 'No se indicó qué precio al mayor editar.' });
		}
		if (!esUuid(productoId)) {
			return fail(400, { exito: false, error: 'Elegí el producto.' });
		}
		if (!esPresentacionMayor(presentacion)) {
			return fail(400, { exito: false, error: 'Elegí bulto, caja o bandeja.' });
		}
		if (unidadesTexto === '' || !Number.isInteger(unidades) || unidades <= 0) {
			return fail(400, {
				exito: false,
				error: 'Las unidades de la presentación deben ser un entero mayor a 0.'
			});
		}
		if (precioTexto === '' || Number.isNaN(precio) || precio < 0 || !Number.isInteger(precio)) {
			return fail(400, {
				exito: false,
				error: 'El precio al mayor debe ser un número entero de pesos (sin centavos).'
			});
		}

		try {
			const { data: producto } = await locals.supabase
				.from('productos')
				.select('id, nombre')
				.eq('id', productoId)
				.maybeSingle();

			if (!producto) {
				return fail(404, { exito: false, error: 'El producto elegido no existe.' });
			}

			const actualizado = await actualizarPrecioMayor(
				id,
				{ producto_id: productoId, presentacion, unidades, precio },
				locals.supabase
			);

			return {
				exito: true,
				mensaje: `Precio al mayor actualizado: «${producto.nombre}», ${actualizado.unidades} unidades por ${formatearMoneda(actualizado.precio)}.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	eliminar_precio_mayor: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, {
				exito: false,
				error: 'Solo un administrador puede eliminar precios al mayor.'
			});
		}

		const datos = await request.formData();
		const id = String(datos.get('id') ?? '').trim();

		if (!esUuid(id)) {
			return fail(400, { exito: false, error: 'No se indicó qué precio al mayor eliminar.' });
		}

		try {
			await eliminarPrecioMayor(id, locals.supabase);
			return { exito: true, mensaje: 'Precio al mayor eliminado.' };
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
