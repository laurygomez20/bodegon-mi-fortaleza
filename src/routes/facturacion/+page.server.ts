import { redirect } from '@sveltejs/kit';
import { resolve } from '$app/paths';
import type { PageServerLoad } from './$types';

/**
 * Facturación quedó unificada con Ventas: la venta se registra una sola vez
 * y el comprobante se imprime desde esa misma pantalla.
 * La ruta vieja se mantiene solo como acceso directo redirigido.
 */
export const load: PageServerLoad = async () => {
	redirect(303, resolve('/ventas'));
};
