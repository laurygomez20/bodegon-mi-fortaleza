import { fail, redirect } from '@sveltejs/kit';
import type { Session } from '@supabase/supabase-js';
import { getClienteSupabaseServidor, hayClaveServicio } from '#lib/server/supabase.ts';
import type { Actions } from './$types';

/** Traduce los errores del registro de Supabase a mensajes claros. */
function traducirErrorAuth(mensaje: string): string {
	const texto = mensaje.toLowerCase();
	if (texto.includes('already')) {
		return 'Ya existe una cuenta con ese email.';
	}
	if (texto.includes('validate email') || texto.includes('invalid email')) {
		return 'El email no es válido.';
	}
	if (texto.includes('password')) {
		return 'La contraseña no cumple los requisitos (mínimo 8 caracteres).';
	}
	if (texto.includes('signup') || texto.includes('not allowed')) {
		return (
			'El registro de cuentas está desactivado en Supabase ' +
			'(Authentication → Sign In / Up → Allow new users to sign up).'
		);
	}
	if (texto.includes('rate limit') || texto.includes('security purposes')) {
		return (
			'Supabase no pudo enviar el correo de confirmación: el servicio de email incluido ' +
			'permite muy pocos por hora. Para crear cuentas sin depender de emails, desactivá ' +
			'«Confirm email» en Supabase → Authentication → Sign In / Up ' +
			'(o agregá SUPABASE_SERVICE_ROLE_KEY al archivo .env).'
		);
	}
	return mensaje;
}

/** Mensaje cuando Supabase exige confirmar el email antes de dejar entrar. */
const MENSAJE_CONFIRMACION =
	'Falta confirmar el email: revisá tu casilla (y la carpeta de spam) y abrí el enlace de ' +
	'confirmación. Si el correo no llega, Supabase está limitando los envíos (muy pocos por ' +
	'hora): desactivá «Confirm email» en Supabase → Authentication → Sign In / Up y volvé a intentar.';

/** Mensaje cuando la tabla perfiles existe pero con un rol distinto al elegido. */
const MENSAJE_ROL_DISTINTO =
	'La cuenta se creó, pero el rol guardado no coincide con el elegido: volvé a ejecutar ' +
	'supabase/correcciones.sql (la versión actual) y, si persiste, corregí tu fila en la tabla perfiles.';

/**
 * Creación de cuentas desde la página de registro.
 *
 * Dos caminos:
 *  - Con `SUPABASE_SERVICE_ROLE_KEY` configurada: la cuenta se crea ya
 *    confirmada desde el servidor, sin enviar emails ni tocar el límite de
 *    envíos de Supabase.
 *  - Sin la clave: se usa el registro público (`signUp`). Para poder entrar
 *    al instante, la confirmación de email tiene que estar desactivada en
 *    Supabase (el script supabase/correcciones.sql lo intenta).
 *
 * El rol elegido viaja siempre en `user_metadata`; si la tabla `perfiles`
 * existe (ver supabase/correcciones.sql), ahí queda como fuente oficial.
 */
export const actions: Actions = {
	default: async ({ request, locals }) => {
		const datos = await request.formData();

		const nombre = String(datos.get('nombre') ?? '').trim();
		const apellido = String(datos.get('apellido') ?? '').trim();
		const email = String(datos.get('email') ?? '').trim();
		const contrasena = String(datos.get('password') ?? '');
		const confirmacion = String(datos.get('confirmacion') ?? '');
		const rol = String(datos.get('rol') ?? '');

		// Se devuelven los valores para rellenar el formulario si algo falla
		const valores = { nombre, apellido, email, rol };

		let error: string | null = null;
		if (!nombre) {
			error = 'El nombre es obligatorio.';
		} else if (!apellido) {
			error = 'El apellido es obligatorio.';
		} else if (!email || !email.includes('@')) {
			error = 'El email no es válido.';
		} else if (contrasena.length < 8) {
			error = 'La contraseña debe tener al menos 8 caracteres.';
		} else if (contrasena !== confirmacion) {
			error = 'Las contraseñas no coinciden.';
		} else if (rol !== 'caja' && rol !== 'administrador') {
			error = 'Elegí un rol válido.';
		}

		if (error) {
			return fail(400, { error, ...valores });
		}

		// La redirección queda fuera del try para que el catch no la intercepte
		let destino = '/login';

		try {
			let sesion: Session | null = null;

			if (hayClaveServicio()) {
				// Camino rápido: cuenta creada ya confirmada, sin enviar emails
				const servicio = getClienteSupabaseServidor();
				const { data: creada, error: errCrear } = await servicio.auth.admin.createUser({
					email,
					password: contrasena,
					email_confirm: true,
					user_metadata: { nombre, apellido, rol }
				});

				if (errCrear) {
					return fail(400, { error: traducirErrorAuth(errCrear.message), ...valores });
				}

				// El rol también queda en perfiles si la tabla ya existe
				await servicio
					.from('perfiles')
					.upsert({ id: creada.user.id, email, rol }, { onConflict: 'id' });

				const { data: datosSesion, error: errSesion } =
					await locals.supabase.auth.signInWithPassword({ email, password: contrasena });

				if (errSesion) {
					return fail(500, {
						error: 'La cuenta se creó, pero no se pudo iniciar sesión. Ingresá desde el login.',
						...valores
					});
				}

				sesion = datosSesion.session;
			} else {
				// Camino público (sin service key): el rol viaja en user_metadata
				const { data, error: errCrear } = await locals.supabase.auth.signUp({
					email,
					password: contrasena,
					options: { data: { nombre, apellido, rol } }
				});

				if (errCrear) {
					return fail(400, { error: traducirErrorAuth(errCrear.message), ...valores });
				}

				sesion = data.session;

				if (!sesion) {
					// Supabase no inició sesión (email sin confirmar): probar login
					const { data: datosSesion, error: errSesion } =
						await locals.supabase.auth.signInWithPassword({ email, password: contrasena });

					if (errSesion) {
						const sinConfirmar =
							errSesion.code === 'email_not_confirmed' ||
							errSesion.message.toLowerCase().includes('email not confirmed');
						if (sinConfirmar) {
							return fail(400, { error: MENSAJE_CONFIRMACION, ...valores });
						}
						// La cuenta ya existía con otra contraseña
						return fail(400, { error: 'Ya existe una cuenta con ese email.', ...valores });
					}

					sesion = datosSesion.session;
				}
			}

			if (sesion) {
				// Si perfiles ya existe, el rol guardado debe coincidir con el elegido
				const { data: perfil } = await locals.supabase
					.from('perfiles')
					.select('rol')
					.eq('id', sesion.user.id)
					.maybeSingle();

				if (perfil && perfil.rol !== rol) {
					return fail(500, { error: MENSAJE_ROL_DISTINTO, ...valores });
				}

				destino = '/';
			}
		} catch {
			return fail(500, {
				error:
					'No se pudo crear la cuenta por un problema de conexión. Intentá de nuevo en unos segundos.',
				...valores
			});
		}

		redirect(303, destino);
	}
};
