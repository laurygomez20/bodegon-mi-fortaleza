import { defineEnvVars } from '@sveltejs/kit/env';

export const variables = defineEnvVars({
	PUBLIC_SUPABASE_URL: {
		public: true,
		static: true,
		description: 'URL del proyecto de Supabase'
	},
	PUBLIC_SUPABASE_ANON_KEY: {
		public: true,
		static: true,
		description: 'Clave publishable/anon de Supabase (segura para el navegador)'
	},
	SUPABASE_SERVICE_ROLE_KEY: {
		public: false,
		static: false,
		// Opcional: si no está definida, devuelve undefined en lugar de fallar el arranque.
		schema: (valor) => valor || undefined,
		description:
			'Clave service_role de Supabase (secreto de servidor, usada para crear productos; nunca debe llegar al navegador)'
	}
});
