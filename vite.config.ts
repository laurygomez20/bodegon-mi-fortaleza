import tailwindcss from '@tailwindcss/vite';
import adapter from '@sveltejs/adapter-auto';
import { sveltekit } from '@sveltejs/kit/vite';
import { defineConfig } from 'vite';

export default defineConfig({
	plugins: [
		tailwindcss(),
		sveltekit({
			compilerOptions: {
				// Force runes mode for the project, except for libraries. Can be removed in svelte 6.
				runes: ({ filename }) =>
					filename.split(/[/\\]/).includes('node_modules') ? undefined : true
			},

			// En Vercel, adapter-auto detecta el entorno y usa @sveltejs/adapter-vercel
			// (instalado). Antes de un `vercel build` local en Windows, usá WSL o
			// modo desarrollador: el adapter de Vercel crea symlinks.
			adapter: adapter()
		})
	]
});
