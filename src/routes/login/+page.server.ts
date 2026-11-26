import { fail, redirect } from '@sveltejs/kit';
import type { Actions } from './$types';

export const actions: Actions = {
	default: async ({ request, locals }) => {
		const datos = await request.formData();
		const email = String(datos.get('email') ?? '').trim();
		const contrasena = String(datos.get('password') ?? '');

		if (!email || !contrasena) {
			return fail(400, { error: 'Completá el email y la contraseña.', email });
		}

		const { error } = await locals.supabase.auth.signInWithPassword({
			email,
			password: contrasena
		});

		if (error) {
			const sinConfirmar =
				error.code === 'email_not_confirmed' ||
				error.message.toLowerCase().includes('email not confirmed');
			const mensaje = sinConfirmar
				? 'Falta confirmar el email: abrí el enlace que te enviamos por correo (revisá también la carpeta de spam) y volvé a intentar.'
				: 'Email o contraseña incorrectos.';
			return fail(400, { error: mensaje, email });
		}

		redirect(303, '/');
	}
};
