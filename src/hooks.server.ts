import { redirect } from '@sveltejs/kit';
import type { Handle } from '@sveltejs/kit/hooks';
import { crearClienteUsuario } from '#lib/server/supabase.ts';

/**
 * Headers de respuesta que SvelteKit serializa al hidratar datos de `load`.
 *
 * Por defecto no se serializa ninguno, y el cliente de Supabase (PostgREST)
 * lee `content-range` al listar filas, lo que rompía el SSR de `/productos`
 * con el error `load_response_header_not_serialized`.
 */
const HEADERS_SERIALIZABLES = new Set([
	'content-type',
	'content-length',
	'content-range', // PostgREST (Supabase) lo devuelve en los listados
	'x-total-count'
]);

export const handle: Handle = async ({ event, resolve }) => {
	// Cliente de Supabase con la sesión del usuario (cookies del pedido)
	event.locals.supabase = crearClienteUsuario(event);

	const {
		data: { user }
	} = await event.locals.supabase.auth.getUser();
	event.locals.usuario = user;
	event.locals.rol = null;

	if (user) {
		// El rol oficial vive en la tabla `perfiles` (ver supabase/correcciones.sql).
		// Si la tabla todavía no existe (script sin ejecutar), se usa el rol que
		// la persona eligió al registrarse, guardado en sus metadatos.
		const rolElegido = user.user_metadata?.rol;
		const rolMetadata = rolElegido === 'administrador' || rolElegido === 'caja' ? rolElegido : null;

		try {
			const { data } = await event.locals.supabase
				.from('perfiles')
				.select('rol')
				.eq('id', user.id)
				.maybeSingle();
			event.locals.rol =
				data?.rol === 'administrador' || data?.rol === 'caja' ? data.rol : (rolMetadata ?? 'caja');
		} catch {
			event.locals.rol = rolMetadata ?? 'caja';
		}
	}

	// Rutas accesibles sin sesión (login y creación de cuenta)
	const RUTAS_PUBLICAS = new Set(['/login', '/registro']);

	// Solo se redirigen pedidos a rutas reales (los archivos estáticos no tienen route.id)
	if (!user && event.route.id !== null && !RUTAS_PUBLICAS.has(event.route.id)) {
		redirect(303, '/login');
	}
	if (user && event.route.id !== null && RUTAS_PUBLICAS.has(event.route.id)) {
		redirect(303, '/');
	}

	return resolve(event, {
		filterSerializedResponseHeaders: (name) => HEADERS_SERIALIZABLES.has(name.toLowerCase())
	});
};
