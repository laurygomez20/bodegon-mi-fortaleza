<script lang="ts">
	import { resolve } from '$app/paths';
	import { enhance } from '$app/forms';
	import type { PageProps } from './$types';

	let { form }: PageProps = $props();
	let guardando = $state(false);
</script>

<div class="mx-auto mt-16 max-w-md">
	<div class="rounded-lg border border-slate-200 bg-white p-8">
		<h1 class="text-2xl font-bold text-slate-900">Crear cuenta</h1>
		<p class="mt-2 text-sm text-slate-600">Completá tus datos para empezar a usar el sistema.</p>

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
			<div class="grid gap-4 sm:grid-cols-2">
				<label class="block text-sm font-medium text-slate-700">
					Nombre
					<input
						type="text"
						name="nombre"
						value={form?.nombre ?? ''}
						required
						placeholder="Ej.: María"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					/>
				</label>
				<label class="block text-sm font-medium text-slate-700">
					Apellido
					<input
						type="text"
						name="apellido"
						value={form?.apellido ?? ''}
						required
						placeholder="Ej.: González"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					/>
				</label>
			</div>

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

			<div class="grid gap-4 sm:grid-cols-2">
				<label class="block text-sm font-medium text-slate-700">
					Contraseña
					<input
						type="password"
						name="password"
						required
						minlength="8"
						autocomplete="new-password"
						placeholder="Mínimo 8 caracteres"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					/>
				</label>
				<label class="block text-sm font-medium text-slate-700">
					Confirmar contraseña
					<input
						type="password"
						name="confirmacion"
						required
						minlength="8"
						autocomplete="new-password"
						placeholder="Repetí la contraseña"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					/>
				</label>
			</div>

			<fieldset class="block">
				<legend class="text-sm font-medium text-slate-700">Rol</legend>
				<div class="mt-2 grid grid-cols-2 gap-3">
					<label
						class="flex cursor-pointer items-start gap-3 rounded-md border border-slate-300 bg-white p-3 has-[:checked]:border-blue-600 has-[:checked]:bg-blue-50"
					>
						<input
							type="radio"
							name="rol"
							value="caja"
							class="mt-1"
							checked={form?.rol !== 'administrador'}
						/>
						<span>
							<span class="block text-sm font-medium text-slate-900">Caja</span>
							<span class="block text-xs text-slate-500">Ver y buscar productos</span>
						</span>
					</label>
					<label
						class="flex cursor-pointer items-start gap-3 rounded-md border border-slate-300 bg-white p-3 has-[:checked]:border-blue-600 has-[:checked]:bg-blue-50"
					>
						<input
							type="radio"
							name="rol"
							value="administrador"
							class="mt-1"
							checked={form?.rol === 'administrador'}
						/>
						<span>
							<span class="block text-sm font-medium text-slate-900">Administrador</span>
							<span class="block text-xs text-slate-500">Gestión completa del sistema</span>
						</span>
					</label>
				</div>
			</fieldset>

			<button
				type="submit"
				disabled={guardando}
				class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:opacity-50"
			>
				{guardando ? 'Creando cuenta…' : 'Crear cuenta'}
			</button>
		</form>

		<p class="mt-6 text-center text-sm text-slate-600">
			¿Ya tenés cuenta?
			<a href={resolve('/login')} class="font-medium text-blue-600 hover:text-blue-700"
				>Iniciar sesión</a
			>
		</p>
	</div>
</div>
