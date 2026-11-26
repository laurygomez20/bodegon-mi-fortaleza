import type { SupabaseClient, User } from '@supabase/supabase-js';

declare global {
	namespace App {
		interface Locals {
			/** Cliente de Supabase con la sesión del usuario (cookies) */
			supabase: SupabaseClient;
			/** Usuario autenticado o null */
			usuario: User | null;
			/** Rol del usuario: 'caja', 'administrador' o null si no hay sesión */
			rol: 'caja' | 'administrador' | null;
		}
		// interface Error {}
		// interface PageData {}
		// interface PageState {}
		// interface Platform {}
	}
}

export {};
