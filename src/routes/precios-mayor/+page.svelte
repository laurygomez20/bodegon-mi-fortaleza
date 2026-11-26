<script lang="ts">
	import { enhance } from '$app/forms';
	import { resolve } from '$app/paths';
	import { formatearMoneda } from '#lib/formato.ts';
	import {
		etiquetaPresentacionMayor,
		PRESENTACIONES_MAYOR,
		type PrecioMayor
	} from '#lib/precios-mayor.ts';
	import type { PageProps } from './$types';

	let { data, form }: PageProps = $props();

	let guardando = $state(false);
	let guardandoEdicion = $state(false);
	let editandoId = $state<string | null>(null);
	let busqueda = $state('');

	const nombresProductos = $derived(
		new Map(data.productos.map((producto) => [producto.id, producto.nombre]))
	);

	/** Precios al mayor ordenados por nombre de producto, para el catálogo del cajero. */
	const preciosOrdenados = $derived(
		[...data.preciosMayor].sort((a, b) => {
			const nombreA = nombresProductos.get(a.producto_id) ?? '';
			const nombreB = nombresProductos.get(b.producto_id) ?? '';
			return nombreA.localeCompare(nombreB, 'es') || a.presentacion.localeCompare(b.presentacion);
		})
	);

	const preciosFiltrados = $derived(
		preciosOrdenados.filter((precio) => {
			const q = busqueda.trim().toLowerCase();
			if (!q) return true;
			const nombre = nombresProductos.get(precio.producto_id) ?? '';
			return nombre.toLowerCase().includes(q);
		})
	);

	function nombreProducto(precio: PrecioMayor): string {
		return nombresProductos.get(precio.producto_id) ?? 'Producto eliminado';
	}

	function precioPorUnidad(precio: PrecioMayor): number {
		return precio.unidades > 0 ? precio.precio / precio.unidades : precio.precio;
	}
</script>

<div class="flex flex-wrap items-center justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Precios al mayor</h1>
		<p class="mt-1 text-sm text-slate-500">
			{data.rol === 'administrador'
				? 'Cargá el precio por bulto, caja o bandeja. Se usan en Ventas como una opción aparte, más barata que la unidad.'
				: 'Precios por bulto, caja o bandeja. Para vender al mayor, usá Ventas.'}
		</p>
	</div>
	{#if data.rol === 'caja'}
		<a
			href={resolve('/ventas')}
			class="rounded-md bg-emerald-600 px-4 py-2 text-sm font-medium text-white hover:bg-emerald-700"
		>
			Ir a Ventas
		</a>
	{/if}
</div>

{#if data.errorPrecios}
	<div class="mt-6 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
		No se pudieron cargar los precios al mayor: {data.errorPrecios}
		<span class="mt-1 block text-xs">Ejecutá la sección 16 de supabase/correcciones.sql.</span>
	</div>
{:else if data.rol === 'administrador'}
	{#if form}
		{#if form.exito}
			<div class="mt-6 rounded-md bg-green-50 px-4 py-3 text-sm text-green-800">
				{form.mensaje}
			</div>
		{:else}
			<div class="mt-6 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
				{form.error}
			</div>
		{/if}
	{/if}

	<section class="mt-6 rounded-lg border border-emerald-200 bg-white p-5">
		<h2 class="text-lg font-semibold text-slate-900">Administrar precios al mayor</h2>

		{#if data.productos.length === 0}
			<p class="mt-4 text-sm text-slate-500">Primero cargá productos en la sección Productos.</p>
		{:else}
			<form
				method="POST"
				action="?/crear_precio_mayor"
				use:enhance={() => {
					guardando = true;
					return async ({ update, result, formElement }) => {
						guardando = false;
						await update();
						if (result.type === 'success') formElement.reset();
					};
				}}
				class="mt-4 grid gap-3 sm:grid-cols-2 lg:grid-cols-[2fr_1fr_1fr_1fr_auto]"
			>
				<label class="block text-sm font-medium text-slate-700">
					Producto
					<select
						name="producto_id"
						required
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
					>
						<option value="">Elegí un producto…</option>
						{#each data.productos as producto (producto.id)}
							<option value={producto.id}>{producto.nombre}</option>
						{/each}
					</select>
				</label>
				<label class="block text-sm font-medium text-slate-700">
					Presentación
					<select
						name="presentacion"
						required
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
					>
						{#each PRESENTACIONES_MAYOR as opcion (opcion.valor)}
							<option value={opcion.valor}>{opcion.etiqueta}</option>
						{/each}
					</select>
				</label>
				<label class="block text-sm font-medium text-slate-700">
					Unidades que trae
					<input
						type="number"
						name="unidades"
						required
						min="1"
						step="1"
						placeholder="24"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
					/>
				</label>
				<label class="block text-sm font-medium text-slate-700">
					Precio al mayor (total)
					<input
						type="number"
						name="precio"
						required
						min="0"
						step="1"
						placeholder="0"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
					/>
				</label>
				<div class="flex items-end">
					<button
						type="submit"
						disabled={guardando}
						class="w-full rounded-md bg-emerald-600 px-4 py-2 text-sm font-medium text-white hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
					>
						{guardando ? 'Agregando…' : 'Agregar'}
					</button>
				</div>
			</form>
		{/if}

		{#if data.preciosMayor.length === 0}
			<p class="mt-5 text-sm text-slate-500">Todavía no hay precios al mayor cargados.</p>
		{:else}
			<div class="mt-5 overflow-x-auto">
				<table class="w-full text-sm">
					<thead>
						<tr
							class="border-b border-slate-200 text-left text-xs tracking-wide text-slate-500 uppercase"
						>
							<th class="py-2 pr-3 font-medium">Producto</th>
							<th class="py-2 pr-3 font-medium">Presentación</th>
							<th class="py-2 pr-3 text-right font-medium">Unidades</th>
							<th class="py-2 pr-3 text-right font-medium">Precio</th>
							<th class="py-2 pr-3 text-right font-medium">Por unidad</th>
							<th class="py-2 text-right font-medium"></th>
						</tr>
					</thead>
					<tbody>
						{#each data.preciosMayor as precioMayor (precioMayor.id)}
							{#if editandoId === precioMayor.id}
								<tr class="border-b border-slate-100 bg-emerald-50/40">
									<td colspan="6" class="py-3">
										<form
											method="POST"
											action="?/editar_precio_mayor"
											use:enhance={() => {
												guardandoEdicion = true;
												return async ({ update, result }) => {
													guardandoEdicion = false;
													await update();
													if (result.type === 'success') editandoId = null;
												};
											}}
											class="grid items-end gap-3 sm:grid-cols-[2fr_1fr_1fr_1fr_auto]"
										>
											<input type="hidden" name="id" value={precioMayor.id} />
											<label class="block text-xs font-medium text-slate-700">
												Producto
												<select
													name="producto_id"
													value={precioMayor.producto_id}
													required
													class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
												>
													{#each data.productos as producto (producto.id)}
														<option value={producto.id}>{producto.nombre}</option>
													{/each}
												</select>
											</label>
											<label class="block text-xs font-medium text-slate-700">
												Presentación
												<select
													name="presentacion"
													value={precioMayor.presentacion}
													required
													class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
												>
													{#each PRESENTACIONES_MAYOR as opcion (opcion.valor)}
														<option value={opcion.valor}>{opcion.etiqueta}</option>
													{/each}
												</select>
											</label>
											<label class="block text-xs font-medium text-slate-700">
												Unidades
												<input
													type="number"
													name="unidades"
													value={precioMayor.unidades}
													min="1"
													step="1"
													required
													class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
												/>
											</label>
											<label class="block text-xs font-medium text-slate-700">
												Precio
												<input
													type="number"
													name="precio"
													value={precioMayor.precio}
													min="0"
													step="1"
													required
													class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
												/>
											</label>
											<div class="flex gap-2">
												<button
													type="submit"
													disabled={guardandoEdicion}
													class="rounded-md bg-emerald-600 px-3 py-2 text-xs font-medium text-white hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
												>
													{guardandoEdicion ? 'Guardando…' : 'Guardar'}
												</button>
												<button
													type="button"
													onclick={() => (editandoId = null)}
													class="rounded-md border border-slate-300 px-3 py-2 text-xs font-medium text-slate-700 hover:bg-white"
												>
													Cancelar
												</button>
											</div>
										</form>
									</td>
								</tr>
							{:else}
								<tr class="border-b border-slate-100">
									<td class="py-2 pr-3 text-slate-900">{nombreProducto(precioMayor)}</td>
									<td class="py-2 pr-3 text-slate-700">
										{etiquetaPresentacionMayor(precioMayor.presentacion)}
									</td>
									<td class="py-2 pr-3 text-right text-slate-700 tabular-nums">
										{precioMayor.unidades}
									</td>
									<td class="py-2 pr-3 text-right font-semibold text-slate-900 tabular-nums">
										{formatearMoneda(precioMayor.precio)}
									</td>
									<td class="py-2 pr-3 text-right text-slate-500 tabular-nums">
										{formatearMoneda(precioPorUnidad(precioMayor))}
									</td>
									<td class="py-2 text-right whitespace-nowrap">
										<div class="flex items-center justify-end gap-3">
											<button
												type="button"
												onclick={() => (editandoId = precioMayor.id)}
												class="rounded-md bg-emerald-600 px-2.5 py-1 text-xs font-medium text-white hover:bg-emerald-700"
											>
												Editar
											</button>
											<form method="POST" action="?/eliminar_precio_mayor" use:enhance>
												<input type="hidden" name="id" value={precioMayor.id} />
												<button type="submit" class="text-xs text-red-600 hover:text-red-800">
													Eliminar
												</button>
											</form>
										</div>
									</td>
								</tr>
							{/if}
						{/each}
					</tbody>
				</table>
			</div>
		{/if}
	</section>
{:else}
	<section class="mt-6 rounded-lg border border-emerald-200 bg-white">
		<div class="border-b border-emerald-100 bg-emerald-50 p-4">
			<label class="block text-sm font-medium text-emerald-900">
				Buscar producto
				<input
					type="search"
					placeholder="Nombre del producto…"
					bind:value={busqueda}
					class="mt-1 w-full rounded-md border border-emerald-200 px-3 py-2 text-sm text-slate-900 focus:border-emerald-500 focus:outline-none"
				/>
			</label>
		</div>

		{#if preciosFiltrados.length === 0}
			<div class="p-8 text-center text-sm text-slate-500">
				{#if busqueda.trim()}
					No hay precios al mayor para «{busqueda}».
				{:else}
					Todavía no hay precios al mayor cargados. El administrador puede cargarlos desde esta
					misma sección.
				{/if}
			</div>
		{:else}
			<div class="overflow-x-auto">
				<table class="w-full text-sm">
					<thead>
						<tr
							class="border-b border-slate-200 text-left text-xs tracking-wide text-slate-500 uppercase"
						>
							<th class="px-4 py-2 font-medium">Producto</th>
							<th class="px-4 py-2 font-medium">Presentación</th>
							<th class="px-4 py-2 text-right font-medium">Unidades</th>
							<th class="px-4 py-2 text-right font-medium">Precio</th>
							<th class="px-4 py-2 text-right font-medium">Por unidad</th>
						</tr>
					</thead>
					<tbody>
						{#each preciosFiltrados as precio (precio.id)}
							<tr class="border-b border-slate-100">
								<td class="px-4 py-3 font-medium text-slate-900">{nombreProducto(precio)}</td>
								<td class="px-4 py-3 text-slate-700">
									{etiquetaPresentacionMayor(precio.presentacion)}
								</td>
								<td class="px-4 py-3 text-right text-slate-700 tabular-nums">
									{precio.unidades}
								</td>
								<td class="px-4 py-3 text-right font-semibold text-emerald-800 tabular-nums">
									{formatearMoneda(precio.precio)}
								</td>
								<td class="px-4 py-3 text-right text-slate-500 tabular-nums">
									{formatearMoneda(precioPorUnidad(precio))}
								</td>
							</tr>
						{/each}
					</tbody>
				</table>
			</div>
		{/if}
	</section>
{/if}
