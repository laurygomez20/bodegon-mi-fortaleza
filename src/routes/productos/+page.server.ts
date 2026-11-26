import { fail } from '@sveltejs/kit';
import {
	actualizarProducto,
	ajustarStock,
	crearProducto,
	eliminarProducto,
	listarProductos,
	MAXIMO_BULTOS_POR_OPERACION,
	obtenerProducto,
	STOCK_MINIMO_POR_DEFECTO,
	traducirError,
	type Producto
} from '#lib/productos.ts';
import { esPresentacion, unidadesPorPresentacion, type Presentacion } from '#lib/ventas.ts';
import type { Actions, PageServerLoad } from './$types';

interface ValoresProducto {
	id: string;
	nombre: string;
	codigo_barra: string;
	precio: string;
	stock: string;
	stock_minimo: string;
	/** Cómo viene el producto: suelto, por bulto o por caja. */
	empaque: Presentacion;
	/** Unidades que trae el bulto o la caja elegida. */
	unidades_empaque: string;
}

const VALORES_VACIOS: ValoresProducto = {
	id: '',
	nombre: '',
	codigo_barra: '',
	precio: '',
	stock: '',
	stock_minimo: String(STOCK_MINIMO_POR_DEFECTO),
	empaque: 'unidad',
	unidades_empaque: '24'
};

/** Respuesta de error con la misma forma en todas las acciones. */
function fallo(status: number, error: string, valores: Partial<ValoresProducto> = {}) {
	return fail(status, { exito: false, error, ...VALORES_VACIOS, ...valores });
}

/**
 * Límite de bultos por operación. Solo aplica a productos que se venden por
 * bulto: el stock se guarda en unidades, así que el máximo real es
 * 100 × unidades por bulto.
 */
function errorLimiteBultos(unidadesPorBulto: number, unidadesAgregadas: number): string | null {
	if (unidadesPorBulto <= 1) return null;
	const maximo = MAXIMO_BULTOS_POR_OPERACION * unidadesPorBulto;
	if (unidadesAgregadas > maximo) {
		return `No podés agregar más de ${MAXIMO_BULTOS_POR_OPERACION} bultos en una sola operación (máximo ${maximo} unidades).`;
	}
	return null;
}

/** Lee y valida los campos del formulario (fuente de verdad: el servidor). */
function leerProducto(datos: FormData) {
	const id = String(datos.get('id') ?? '').trim();
	const nombre = String(datos.get('nombre') ?? '').trim();
	const codigoBarra = String(datos.get('codigo_barra') ?? '').trim();
	const precioTexto = String(datos.get('precio') ?? '').trim();
	const stockTexto = String(datos.get('stock') ?? '').trim();
	const stockMinimoTexto = String(datos.get('stock_minimo') ?? '').trim();
	const empaqueTexto = String(datos.get('empaque') ?? '').trim();
	const unidadesEmpaqueTexto = String(datos.get('unidades_empaque') ?? '').trim();

	const precio = Number(precioTexto);
	const stock = Number(stockTexto);
	const stockMinimo = stockMinimoTexto === '' ? STOCK_MINIMO_POR_DEFECTO : Number(stockMinimoTexto);
	const empaque = esPresentacion(empaqueTexto) ? empaqueTexto : null;
	const unidadesEmpaque = Number(unidadesEmpaqueTexto);

	let error: string | null = null;
	if (!nombre) {
		error = 'El nombre es obligatorio.';
	} else if (
		precioTexto === '' ||
		Number.isNaN(precio) ||
		precio < 0 ||
		!Number.isInteger(precio)
	) {
		error = 'El precio debe ser un número entero de pesos (sin centavos).';
	} else if (stockTexto === '' || Number.isNaN(stock) || stock < 0 || !Number.isInteger(stock)) {
		error = 'El stock debe ser un número entero mayor o igual a 0.';
	} else if (
		stockMinimoTexto !== '' &&
		(Number.isNaN(stockMinimo) || stockMinimo < 0 || !Number.isInteger(stockMinimo))
	) {
		error = 'El stock mínimo debe ser un número entero mayor o igual a 0.';
	} else if (!empaque) {
		error = 'Elegí cómo viene el producto: por unidad, por bulto o por caja.';
	} else if (
		empaque !== 'unidad' &&
		(unidadesEmpaqueTexto === '' ||
			Number.isNaN(unidadesEmpaque) ||
			unidadesEmpaque < 2 ||
			!Number.isInteger(unidadesEmpaque))
	) {
		error =
			empaque === 'bulto'
				? 'El bulto debe traer un número entero de unidades mayor o igual a 2.'
				: 'La caja debe traer un número entero de unidades mayor o igual a 2.';
	}

	// Si viene suelto, los dos factores quedan en 1 (no se vende por bulto ni
	// por caja). Si viene por bulto o por caja, se guarda el factor elegido.
	const unidadesPorBulto = empaque === 'bulto' ? unidadesEmpaque : 1;
	const unidadesPorCaja = empaque === 'caja' ? unidadesEmpaque : 1;

	const valores: ValoresProducto = {
		id,
		nombre,
		codigo_barra: codigoBarra,
		precio: precioTexto,
		stock: stockTexto,
		stock_minimo: stockMinimoTexto || String(STOCK_MINIMO_POR_DEFECTO),
		empaque: empaque ?? 'unidad',
		unidades_empaque: unidadesEmpaqueTexto
	};

	return {
		id,
		nombre,
		codigoBarra,
		precio,
		stock,
		stockMinimo,
		unidadesPorBulto,
		unidadesPorCaja,
		error,
		valores
	};
}

export const load: PageServerLoad = async ({ locals }) => {
	try {
		// Se lista con la sesión del usuario: sin login, la RLS no deja leer
		const productos = await listarProductos(locals.supabase);
		return { productos, error: null };
	} catch (e) {
		return { productos: [] as Producto[], error: traducirError(e) };
	}
};

/**
 * Inventario (solo administradores).
 *
 * Las escrituras usan el cliente con la sesión del usuario; las políticas RLS
 * de supabase/correcciones.sql permiten escribir únicamente a administradores.
 * La validación se hace acá (fuente de verdad) además de la del navegador,
 * porque cualquier cliente podría llamar a la API directamente.
 */
export const actions: Actions = {
	crear: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fallo(403, 'Solo un administrador puede crear productos.');
		}

		const {
			nombre,
			codigoBarra,
			precio,
			stock,
			stockMinimo,
			unidadesPorBulto,
			unidadesPorCaja,
			error,
			valores
		} = leerProducto(await request.formData());

		if (error) {
			return fallo(400, error, valores);
		}

		const errorBultos = errorLimiteBultos(unidadesPorBulto, stock);
		if (errorBultos) {
			return fallo(400, errorBultos, valores);
		}

		try {
			const producto = await crearProducto(
				{
					nombre,
					codigo_barra: codigoBarra || null,
					precio,
					stock,
					stock_minimo: stockMinimo,
					unidades_por_bulto: unidadesPorBulto,
					unidades_por_caja: unidadesPorCaja
				},
				locals.supabase
			);
			return { exito: true, mensaje: `Producto «${producto.nombre}» agregado correctamente.` };
		} catch (e) {
			return fallo(500, traducirError(e), valores);
		}
	},

	editar: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fallo(403, 'Solo un administrador puede editar productos.');
		}

		const {
			id,
			nombre,
			codigoBarra,
			precio,
			stock,
			stockMinimo,
			unidadesPorBulto,
			unidadesPorCaja,
			error,
			valores
		} = leerProducto(await request.formData());

		if (!id) {
			return fallo(400, 'No se indicó qué producto editar.');
		}
		if (error) {
			return fallo(400, error, valores);
		}

		try {
			const anterior = await obtenerProducto(id, locals.supabase);
			if (!anterior) {
				return fallo(404, 'No se encontró el producto o no tenés permiso para editarlo.', valores);
			}

			// Solo se controla lo que se agrega: si el producto ya tenía más de
			// 100 bultos acumulados, editar otros campos no debe bloquearse.
			const errorBultos = errorLimiteBultos(unidadesPorBulto, Math.max(0, stock - anterior.stock));
			if (errorBultos) {
				return fallo(400, errorBultos, valores);
			}

			const producto = await actualizarProducto(
				id,
				{
					nombre,
					codigo_barra: codigoBarra || null,
					precio,
					stock,
					stock_minimo: stockMinimo,
					unidades_por_bulto: unidadesPorBulto,
					unidades_por_caja: unidadesPorCaja
				},
				locals.supabase
			);
			return { exito: true, mensaje: `Producto «${producto.nombre}» actualizado correctamente.` };
		} catch (e) {
			return fallo(500, traducirError(e), valores);
		}
	},

	eliminar: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fallo(403, 'Solo un administrador puede eliminar productos.');
		}

		const datos = await request.formData();
		const id = String(datos.get('id') ?? '').trim();
		const nombre = String(datos.get('nombre') ?? '').trim();

		if (!id) {
			return fallo(400, 'No se indicó qué producto eliminar.');
		}

		try {
			await eliminarProducto(id, locals.supabase);
			return {
				exito: true,
				mensaje: nombre ? `Producto «${nombre}» eliminado.` : 'Producto eliminado.'
			};
		} catch (e) {
			return fallo(500, traducirError(e), { id, nombre });
		}
	},

	ajustar_stock: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fallo(403, 'Solo un administrador puede ajustar el stock.');
		}

		const datos = await request.formData();
		const id = String(datos.get('id') ?? '').trim();
		const nombre = String(datos.get('nombre') ?? '').trim();
		const presentacion = String(datos.get('presentacion') ?? 'unidad');
		const cantidadTexto = String(datos.get('cantidad') ?? '').trim();
		const cantidad = Number(cantidadTexto);

		if (!id) {
			return fallo(400, 'No se indicó qué producto actualizar.');
		}
		if (!esPresentacion(presentacion)) {
			return fallo(400, 'Elegí una presentación válida (unidad, bulto o caja).', {
				id,
				nombre
			});
		}
		if (
			cantidadTexto === '' ||
			Number.isNaN(cantidad) ||
			cantidad <= 0 ||
			!Number.isInteger(cantidad)
		) {
			return fallo(400, 'La cantidad a reponer debe ser un número entero mayor a 0.', {
				id,
				nombre
			});
		}
		if (presentacion === 'bulto' && cantidad > MAXIMO_BULTOS_POR_OPERACION) {
			return fallo(
				400,
				`No podés reponer más de ${MAXIMO_BULTOS_POR_OPERACION} bultos en una sola operación.`,
				{ id, nombre }
			);
		}

		try {
			const producto = await obtenerProducto(id, locals.supabase);
			if (!producto) {
				return fallo(404, 'No se encontró el producto o no tenés permiso para editarlo.', {
					id,
					nombre
				});
			}

			const unidades = cantidad * unidadesPorPresentacion(producto, presentacion);
			const actualizado = await ajustarStock(id, producto.stock + unidades, locals.supabase);
			return {
				exito: true,
				mensaje: `Se sumaron ${unidades} unidades a «${actualizado.nombre}» (stock: ${actualizado.stock}).`
			};
		} catch (e) {
			return fallo(500, traducirError(e), { id, nombre });
		}
	}
};
