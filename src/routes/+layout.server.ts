import { STOCK_MINIMO_POR_DEFECTO, type Producto } from '#lib/productos.ts';
import type { LayoutServerLoad } from './$types';

type ProductoStockBajo = Pick<Producto, 'id' | 'nombre' | 'stock' | 'stock_minimo'>;

export const load: LayoutServerLoad = async ({ locals }) => {
	const meta = locals.usuario?.user_metadata ?? {};
	const rol = locals.rol;

	// El administrador ve en el encabezado cuántos productos necesitan reposición.
	let stockBajo: ProductoStockBajo[] = [];
	if (rol === 'administrador') {
		try {
			// Solo se piden las columnas que se muestran y el filtro va a la base:
			// antes se descargaba el catálogo completo para calcular el badge.
			const { data, error } = await locals.supabase
				.from('productos')
				.select('id, nombre, stock, stock_minimo')
				.lte('stock', STOCK_MINIMO_POR_DEFECTO);

			if (error) throw new Error(error.message);

			stockBajo = ((data ?? []) as ProductoStockBajo[]).sort(
				(a, b) => a.stock - b.stock || a.nombre.localeCompare(b.nombre, 'es')
			);
		} catch {
			// Sin el SQL aplicado o sin conexión: la app sigue funcionando sin el aviso.
			stockBajo = [];
		}
	}

	return {
		email: locals.usuario?.email ?? null,
		nombre: typeof meta.nombre === 'string' && meta.nombre ? meta.nombre : null,
		apellido: typeof meta.apellido === 'string' && meta.apellido ? meta.apellido : null,
		rol,
		stockBajo
	};
};
