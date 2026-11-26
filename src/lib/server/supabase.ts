import type { RequestEvent } from '@sveltejs/kit';
import { createServerClient, type CookieMethodsServer } from '@supabase/ssr';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { SUPABASE_SERVICE_ROLE_KEY } from '$app/env/private';
import { PUBLIC_SUPABASE_URL, PUBLIC_SUPABASE_ANON_KEY } from '$app/env/public';

/**
 * Cliente de Supabase ligado a las cookies del request: maneja la sesión
 * del usuario (login, logout, renovación de token). Se crea uno por pedido
 * en `src/hooks.server.ts` y queda disponible en `event.locals.supabase`.
 */
export function crearClienteUsuario(event: RequestEvent): SupabaseClient {
	const cookies: CookieMethodsServer = {
		getAll() {
			return event.cookies.getAll();
		},
		setAll(aEstablecer) {
			aEstablecer.forEach(({ name, value, options }) => {
				event.cookies.set(name, value, { ...options, path: '/' });
			});
		}
	};
	return createServerClient(PUBLIC_SUPABASE_URL, PUBLIC_SUPABASE_ANON_KEY, { cookies });
}

let clienteServidor: SupabaseClient | null = null;

/** ¿Está configurada la service_role key? (permite crear cuentas sin emails) */
export function hayClaveServicio(): boolean {
	return Boolean(SUPABASE_SERVICE_ROLE_KEY);
}

/**
 * Cliente de Supabase con la clave `service_role`, exclusivo del servidor.
 * Puede escribir en la base sin pasar por las políticas RLS (que bloquean
 * la escritura con la clave pública). Nunca debe importarse desde código
 * que se ejecute en el navegador: la carpeta `lib/server` está protegida
 * por SvelteKit y un import desde el cliente falla en tiempo de build.
 */
export function getClienteSupabaseServidor(): SupabaseClient {
	if (!SUPABASE_SERVICE_ROLE_KEY) {
		throw new Error(
			'Falta configurar SUPABASE_SERVICE_ROLE_KEY en el archivo .env. ' +
				'Obtenela en Supabase → Project Settings → API → service_role key ' +
				'(secreta: solo para el servidor).'
		);
	}
	clienteServidor ??= createClient(PUBLIC_SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, {
		auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false }
	});
	return clienteServidor;
}
