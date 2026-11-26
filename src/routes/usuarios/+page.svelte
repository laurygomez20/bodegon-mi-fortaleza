<script lang="ts">
	import { enhance } from '$app/forms';
	import { formatearFecha } from '#lib/formato.ts';
	import type { PageProps } from './$types';

	let { data, form }: PageProps = $props();
</script>

<div>
	<h1 class="text-2xl font-bold text-slate-900">Usuarios y accesos</h1>
	<p class="mt-1 text-sm text-slate-500">
		{data.usuarios.length}
		{data.usuarios.length === 1 ? 'cuenta registrada' : 'cuentas registradas'}
	</p>
</div>

{#if form}
	{#if form.exito}
		<div class="mt-4 rounded-md bg-green-50 px-4 py-3 text-sm text-green-800">
			{form.mensaje}
		</div>
	{:else}
		<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
			{form.error}
		</div>
	{/if}
{/if}

{#if data.error}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
		<strong class="font-semibold">No se pudieron cargar los usuarios:</strong>
		{data.error}
	</div>
{:else}
	<p class="mt-3 text-sm text-slate-500">
		Al eliminar una cuenta se borra su acceso al sistema. Las ventas que ya registró se conservan en
		el historial y en los reportes.
	</p>

	<div class="mt-6 overflow-x-auto rounded-lg border border-slate-200 bg-white">
		<table class="w-full text-left text-sm">
			<thead
				class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
			>
				<tr>
					<th class="px-4 py-3">Email</th>
					<th class="px-4 py-3">Rol</th>
					<th class="px-4 py-3">Alta</th>
					<th class="px-4 py-3 text-right">Acciones</th>
				</tr>
			</thead>
			<tbody class="divide-y divide-slate-200">
				{#each data.usuarios as usuario (usuario.id)}
					{@const esUsuarioActual = usuario.id === data.usuarioActual}
					<tr class="hover:bg-slate-50">
						<td class="px-4 py-3">
							<span class="font-medium text-slate-900">{usuario.email ?? '—'}</span>
							{#if esUsuarioActual}
								<span
									class="ml-2 inline-flex rounded-full bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-600"
								>
									vos
								</span>
							{/if}
						</td>
						<td class="px-4 py-3">
							<form
								method="POST"
								action="?/cambiar_rol"
								use:enhance
								class="flex items-center gap-2"
							>
								<input type="hidden" name="id" value={usuario.id} />
								<select
									name="rol"
									value={usuario.rol}
									disabled={esUsuarioActual}
									class="rounded-md border border-slate-300 px-2 py-1 text-sm capitalize focus:border-blue-500 focus:outline-none disabled:bg-slate-100 disabled:text-slate-500"
								>
									<option value="caja">Caja</option>
									<option value="administrador">Administrador</option>
								</select>
								<button
									type="submit"
									disabled={esUsuarioActual}
									class="rounded-md border border-slate-300 px-2 py-1 text-xs text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-50"
								>
									Guardar
								</button>
							</form>
						</td>
						<td class="px-4 py-3 text-slate-500">{formatearFecha(usuario.creado_en)}</td>
						<td class="px-4 py-3 text-right">
							<form
								method="POST"
								action="?/eliminar"
								use:enhance
								onsubmit={(event) => {
									if (
										!confirm(
											`¿Eliminar la cuenta ${usuario.email ?? ''}? Esta acción no se puede deshacer.`
										)
									) {
										event.preventDefault();
									}
								}}
							>
								<input type="hidden" name="id" value={usuario.id} />
								<button
									type="submit"
									disabled={esUsuarioActual}
									title={esUsuarioActual
										? 'No podés eliminar tu propia cuenta'
										: 'Eliminar la cuenta'}
									class="rounded-md border border-red-200 px-2 py-1 text-xs text-red-700 hover:bg-red-50 disabled:cursor-not-allowed disabled:opacity-40"
								>
									Eliminar
								</button>
							</form>
						</td>
					</tr>
				{/each}
			</tbody>
		</table>
	</div>

	{#if data.usuarios.length === 0}
		<div
			class="mt-6 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
		>
			<p class="font-medium text-slate-700">No hay cuentas para mostrar</p>
			<p class="mt-1 text-sm">
				Los usuarios aparecen acá apenas se registran o se crean desde Supabase.
			</p>
		</div>
	{/if}
{/if}
