import { json } from '@sveltejs/kit';
import { listarProductos, productosConStockBajo } from '#lib/productos.ts';
import type { RequestHandler } from './$types';

/**
 * Productos en alerta de stock bajo para las notificaciones del navegador.
 * Solo responde a administradores; el resto recibe una lista vacía.
 */
export const GET: RequestHandler = async ({ locals }) => {
	if (locals.rol !== 'administrador') {
		return json({ productos: [] });
	}

	try {
		const productos = await listarProductos(locals.supabase);
		return json({
			productos: productosConStockBajo(productos).map(({ id, nombre, stock, stock_minimo }) => ({
				id,
				nombre,
				stock,
				stock_minimo
			}))
		});
	} catch {
		// Sin conexión o sin el SQL aplicado: la app sigue funcionando sin avisos.
		return json({ productos: [] });
	}
};
