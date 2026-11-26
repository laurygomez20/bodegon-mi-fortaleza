<script lang="ts">
	import { resolve } from '$app/paths';
	import { enhance } from '$app/forms';
	import logoLogin from '#lib/assets/logo-local.jpeg';
	import type { PageProps } from './$types';

	let { form }: PageProps = $props();
	let guardando = $state(false);
</script>

<div class="mx-auto mt-16 max-w-sm">
	<div class="rounded-lg border border-slate-200 bg-white p-8">
		<div class="text-center">
			<img
				src={logoLogin}
				alt="Logo de Bodegón Mi Fortaleza"
				class="mx-auto h-32 w-32 rounded-2xl object-contain"
			/>
			<h1 class="mt-3 text-2xl font-bold text-slate-900">Bienvenido a Bodegón Mi Fortaleza</h1>
			<p class="mt-2 text-sm text-slate-600">Iniciá sesión con tu cuenta para usar el sistema.</p>
		</div>

		{#if form?.error}
			<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
				{form.error}
			</div>
		{/if}

		<form
			method="POST"
			use:enhance={() => {
				guardando = true;
				return async ({ update }) => {
					guardando = false;
					await update();
				};
			}}
			class="mt-6 space-y-4"
		>
			<label class="block text-sm font-medium text-slate-700">
				Email
				<input
					type="email"
					name="email"
					value={form?.email ?? ''}
					required
					autocomplete="username"
					placeholder="tu@email.com"
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				/>
			</label>
			<label class="block text-sm font-medium text-slate-700">
				Contraseña
				<input
					type="password"
					name="password"
					required
					autocomplete="current-password"
					placeholder="••••••••"
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				/>
			</label>
			<button
				type="submit"
				disabled={guardando}
				class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:opacity-50"
			>
				{guardando ? 'Ingresando…' : 'Ingresar'}
			</button>
		</form>

		<a
			href={resolve('/registro')}
			class="mt-4 block w-full rounded-md border border-slate-300 bg-white px-4 py-2 text-center text-sm font-medium text-slate-700 hover:bg-slate-50"
		>
			No tengo cuenta · Crear cuenta
		</a>
	</div>
</div>
