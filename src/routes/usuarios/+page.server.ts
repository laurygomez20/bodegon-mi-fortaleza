import { fail, redirect } from '@sveltejs/kit';
import { traducirError } from '#lib/productos.ts';
import type { Actions, PageServerLoad } from './$types';

export interface Perfil {
	id: string;
	email: string | null;
	rol: 'caja' | 'administrador';
	creado_en: string;
}

function soloAdministrador(rol: string | null) {
	if (rol !== 'administrador') {
		redirect(303, '/');
	}
}

export const load: PageServerLoad = async ({ locals }) => {
	soloAdministrador(locals.rol);

	const usuarioActual = locals.usuario?.id ?? null;

	try {
		const { data, error } = await locals.supabase
			.from('perfiles')
			.select('id, email, rol, creado_en')
			.order('creado_en')
			.returns<Perfil[]>();

		if (error) throw new Error(error.message);

		return { usuarios: data ?? [], error: null, usuarioActual };
	} catch (e) {
		return {
			usuarios: [] as Perfil[],
			error: traducirError(e),
			usuarioActual
		};
	}
};

export const actions: Actions = {
	cambiar_rol: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, { exito: false, error: 'Solo un administrador puede cambiar roles.' });
		}

		const datos = await request.formData();
		const id = String(datos.get('id') ?? '').trim();
		const rol = String(datos.get('rol') ?? '');

		if (!id) {
			return fail(400, { exito: false, error: 'No se indicó qué usuario actualizar.' });
		}
		if (rol !== 'caja' && rol !== 'administrador') {
			return fail(400, { exito: false, error: 'Elegí un rol válido.' });
		}
		if (id === locals.usuario?.id) {
			return fail(400, {
				exito: false,
				error: 'No podés cambiar tu propio rol: pedile a otro administrador que lo haga.'
			});
		}

		try {
			const { data, error } = await locals.supabase
				.from('perfiles')
				.update({ rol })
				.eq('id', id)
				.select('email')
				.maybeSingle();

			if (error) throw new Error(error.message);
			if (!data) {
				return fail(404, {
					exito: false,
					error: 'No se encontró el usuario en la tabla perfiles.'
				});
			}

			return {
				exito: true,
				mensaje: `Rol de ${data.email ?? 'la cuenta'} actualizado a ${rol}.`
			};
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	},

	eliminar: async ({ request, locals }) => {
		if (locals.rol !== 'administrador') {
			return fail(403, { exito: false, error: 'Solo un administrador puede eliminar cuentas.' });
		}

		const datos = await request.formData();
		const id = String(datos.get('id') ?? '').trim();

		if (!id) {
			return fail(400, { exito: false, error: 'No se indicó qué cuenta eliminar.' });
		}
		if (id === locals.usuario?.id) {
			return fail(400, { exito: false, error: 'No podés eliminar tu propia cuenta.' });
		}

		try {
			// Se lee el email antes de borrar: el perfil se elimina en cascada
			// junto con la cuenta de Auth.
			const { data: perfil } = await locals.supabase
				.from('perfiles')
				.select('email')
				.eq('id', id)
				.maybeSingle();

			// La función SQL valida el rol, impide borrarse a sí mismo y
			// conserva las ventas ya registradas.
			const { error } = await locals.supabase.rpc('eliminar_usuario', { usuario_id: id });
			if (error) throw new Error(error.message);

			return { exito: true, mensaje: `Cuenta ${perfil?.email ?? ''} eliminada.`.trim() };
		} catch (e) {
			return fail(500, { exito: false, error: traducirError(e) });
		}
	}
};
