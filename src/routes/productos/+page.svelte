<script lang="ts">
	import { enhance } from '$app/forms';
	import { resolve } from '$app/paths';
	import { page } from '$app/state';
	import { formatearFecha, formatearMoneda } from '#lib/formato.ts';
	import {
		esStockBajo,
		MAXIMO_BULTOS_POR_OPERACION,
		STOCK_MINIMO_POR_DEFECTO,
		type Producto
	} from '#lib/productos.ts';
	import { PRESENTACIONES, unidadesPorPresentacion, type Presentacion } from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	let { data, form }: PageProps = $props();

	let busqueda = $state('');
	let modo = $state<'nuevo' | 'editar' | null>(null);
	let editando = $state<Producto | null>(null);
	let guardando = $state(false);

	const soloStockBajo = $derived(page.url.searchParams.get('stock') === 'bajo');
	const cantidadStockBajo = $derived(data.productos.filter(esStockBajo).length);

	const resultados = $derived(
		data.productos.filter((p) => {
			if (soloStockBajo && !esStockBajo(p)) return false;
			const q = busqueda.trim().toLowerCase();
			if (!q) return true;
			return p.nombre.toLowerCase().includes(q) || (p.codigo_barra ?? '').toLowerCase().includes(q);
		})
	);

	// Valores del formulario: prioriza lo que se envió si la acción falló,
	// después el producto que se está editando y, si no, un formulario vacío.
	const valores = $derived.by(() => {
		const vacio = {
			id: '',
			nombre: '',
			codigo_barra: '',
			precio: '',
			stock: '',
			stock_minimo: String(STOCK_MINIMO_POR_DEFECTO),
			empaque: 'unidad' as Presentacion,
			unidades_empaque: '24'
		};
		if (modo === null) return vacio;
		if (form && !form.exito && form.id === (editando?.id ?? '')) {
			return {
				id: form.id,
				nombre: form.nombre,
				codigo_barra: form.codigo_barra,
				precio: form.precio,
				stock: form.stock,
				stock_minimo: form.stock_minimo,
				empaque: form.empaque,
				unidades_empaque: form.unidades_empaque
			};
		}
		if (modo === 'editar' && editando) {
			// Si el producto tiene los dos factores cargados (datos viejos), se
			// muestra la caja; el usuario puede cambiarlo en el selector.
			const empaque: Presentacion =
				editando.unidades_por_caja > 1
					? 'caja'
					: editando.unidades_por_bulto > 1
						? 'bulto'
						: 'unidad';
			const unidades =
				empaque === 'caja'
					? editando.unidades_por_caja
					: empaque === 'bulto'
						? editando.unidades_por_bulto
						: 24;
			return {
				id: editando.id,
				nombre: editando.nombre,
				codigo_barra: editando.codigo_barra ?? '',
				precio: String(editando.precio),
				stock: String(editando.stock),
				stock_minimo: String(editando.stock_minimo),
				empaque,
				unidades_empaque: String(unidades)
			};
		}
		return vacio;
	});

	// El selector de empaque es interactivo: el campo de unidades aparece solo
	// cuando el producto viene por bulto o por caja. Se sincroniza con los
	// valores del formulario (al abrir, editar o si la acción devuelve un error).
	let empaque = $state('unidad');
	let unidadesEmpaque = $state('24');

	// Presentación elegida en la fila de «Reponer» de cada producto. Se usa para
	// limitar la cantidad en el navegador cuando se repone por bulto.
	let reposicion = $state<Record<string, Presentacion>>({});

	/** Unidades máximas que se pueden cargar de una vez (100 bultos). */
	const maximoUnidades = $derived(
		empaque === 'bulto' && modo === 'nuevo'
			? MAXIMO_BULTOS_POR_OPERACION * (Number(unidadesEmpaque) || 1)
			: undefined
	);

	$effect(() => {
		const v = valores;
		empaque = v.empaque;
		unidadesEmpaque = v.unidades_empaque || '24';
	});

	/** Presentaciones completas que entran en el stock (null si no se vende así). */
	function completos(stock: number, factor: number): number | null {
		return factor > 1 ? Math.floor(stock / factor) : null;
	}

	/** Precio de cada presentación según las unidades que trae. */
	function precioPresentacion(
		producto: Producto,
		presentacion: 'unidad' | 'bulto' | 'caja'
	): number {
		return producto.precio * unidadesPorPresentacion(producto, presentacion);
	}

	function alternarNuevo() {
		editando = null;
		modo = modo === 'nuevo' ? null : 'nuevo';
	}

	function abrirEdicion(producto: Producto) {
		editando = producto;
		modo = 'editar';
	}

	function cerrarFormulario() {
		modo = null;
		editando = null;
	}
</script>

<div class="flex flex-wrap items-center justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Productos</h1>
		<p class="mt-1 text-sm text-slate-500">
			{data.productos.length}
			{data.productos.length === 1 ? 'producto cargado' : 'productos cargados'} · el stock que se carga
			acá es el de la sede principal.
			<a href={resolve('/almacenes')} class="font-medium text-blue-600 hover:text-blue-800">
				Ver almacenes y transferencias
			</a>
		</p>
	</div>
	{#if data.rol === 'administrador'}
		<button
			type="button"
			onclick={alternarNuevo}
			class="rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700"
		>
			{modo === null ? 'Nuevo producto' : 'Cancelar'}
		</button>
	{/if}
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
		<strong class="font-semibold">Error al cargar los productos:</strong>
		{data.error}
	</div>
{/if}

{#if modo !== null && data.rol === 'administrador'}
	<form
		method="POST"
		action={modo === 'editar' ? '?/editar' : '?/crear'}
		use:enhance={() => {
			guardando = true;
			return async ({ update, result }) => {
				guardando = false;
				// Limpia el formulario solo cuando se guardó bien; siempre refresca la lista
				await update({ reset: result.type === 'success' });
				if (result.type === 'success') cerrarFormulario();
			};
		}}
		class="mt-6 rounded-lg border border-slate-200 bg-white p-4"
	>
		<div class="flex items-center justify-between">
			<h2 class="text-lg font-semibold text-slate-900">
				{modo === 'editar' ? 'Editar producto' : 'Nuevo producto'}
			</h2>
			<button
				type="button"
				onclick={cerrarFormulario}
				class="text-sm text-slate-500 hover:text-slate-900"
			>
				Cerrar
			</button>
		</div>
		<input type="hidden" name="id" value={valores.id} />
		<div class="mt-4 grid gap-4 sm:grid-cols-2">
			<label class="block text-sm font-medium text-slate-700">
				Nombre
				<input
					type="text"
					name="nombre"
					value={valores.nombre}
					required
					placeholder="Ej.: Harina juana"
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				/>
			</label>
			<label class="block text-sm font-medium text-slate-700">
				Código de barra (opcional)
				<input
					type="text"
					name="codigo_barra"
					value={valores.codigo_barra}
					placeholder="Ej.: 7791234567890"
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				/>
			</label>
			<label class="block text-sm font-medium text-slate-700">
				Precio por unidad (COP)
				<input
					type="number"
					name="precio"
					value={valores.precio}
					required
					min="0"
					step="1"
					placeholder="0"
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				/>
			</label>
			<label class="block text-sm font-medium text-slate-700">
				Stock inicial en la sede principal (unidades)
				<input
					type="number"
					name="stock"
					value={valores.stock}
					required
					min="0"
					step="1"
					max={maximoUnidades}
					placeholder="0"
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				/>
			</label>
			<label class="block text-sm font-medium text-slate-700">
				¿Cómo viene el producto?
				<select
					name="empaque"
					bind:value={empaque}
					class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
				>
					{#each PRESENTACIONES as opcion (opcion.valor)}
						<option value={opcion.valor}>
							{opcion.valor === 'unidad' ? 'Unidad suelta' : `Por ${opcion.etiqueta.toLowerCase()}`}
						</option>
					{/each}
				</select>
			</label>
			{#if empaque === 'unidad'}
				<div
					class="rounded-md border border-dashed border-slate-300 px-3 py-2 text-sm text-slate-500"
				>
					Se vende por unidad suelta: no se carga bulto ni caja.
				</div>
			{:else}
				<label class="block text-sm font-medium text-slate-700">
					Unidades que trae {empaque === 'bulto' ? 'el bulto' : 'la caja'}
					<input
						type="number"
						name="unidades_empaque"
						bind:value={unidadesEmpaque}
						required
						min="2"
						step="1"
						placeholder="24"
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					/>
				</label>
			{/if}
		</div>
		<p class="mt-3 text-xs text-slate-500">
			El stock se carga siempre en unidades y se muestra también en bultos y cajas completas. El
			precio de cada bulto o caja se calcula multiplicando el precio por unidad. Cuando el stock
			quede en {STOCK_MINIMO_POR_DEFECTO} unidades o menos, el producto aparece con el aviso de stock
			bajo. Si el producto viene por bulto, no se pueden cargar más de {MAXIMO_BULTOS_POR_OPERACION}
			bultos por operación.
		</p>
		<button
			type="submit"
			disabled={guardando}
			class="mt-4 rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:opacity-50"
		>
			{guardando ? 'Guardando…' : modo === 'editar' ? 'Guardar cambios' : 'Guardar producto'}
		</button>
	</form>
{/if}

{#if !data.error}
	{#if data.productos.length > 0}
		<div class="mt-6 flex flex-wrap items-center gap-3">
			<input
				type="search"
				placeholder="Buscar por nombre o código de barra…"
				bind:value={busqueda}
				class="min-w-0 flex-1 rounded-md border border-slate-300 bg-white px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
			/>
			{#if soloStockBajo}
				<a
					href={resolve('/productos')}
					class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
				>
					Ver todos
				</a>
			{:else}
				<a
					href="{resolve('/productos')}?stock=bajo"
					class="rounded-md border border-amber-300 bg-amber-50 px-4 py-2 text-sm font-medium text-amber-800 hover:bg-amber-100"
				>
					Solo stock bajo{cantidadStockBajo > 0 ? ` (${cantidadStockBajo})` : ''}
				</a>
			{/if}
		</div>
	{/if}

	{#if data.productos.length === 0}
		<div
			class="mt-6 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
		>
			<p class="font-medium text-slate-700">Todavía no hay productos cargados</p>
			<p class="mt-1 text-sm">Agregá el primero con el botón «Nuevo producto».</p>
		</div>
	{:else if resultados.length === 0}
		<div
			class="mt-6 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
		>
			{#if soloStockBajo}
				<p class="font-medium text-slate-700">No hay productos con stock bajo</p>
				<p class="mt-1 text-sm">Todos los productos están por encima de su mínimo.</p>
			{:else}
				<p>No se encontraron productos que coincidan con «{busqueda}».</p>
			{/if}
		</div>
	{:else}
		<div class="mt-4 overflow-x-auto rounded-lg border border-slate-200 bg-white">
			<table class="w-full text-left text-sm">
				<thead
					class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
				>
					<tr>
						<th class="px-4 py-3">Nombre</th>
						<th class="px-4 py-3">Código de barra</th>
						<th class="px-4 py-3 text-right">Precio unidad (COP)</th>
						<th class="px-4 py-3">Presentaciones</th>
						<th class="px-4 py-3 text-right">Unidades (central)</th>
						<th class="px-4 py-3 text-right">Bultos</th>
						<th class="px-4 py-3 text-right">Cajas</th>
						{#if data.rol === 'administrador'}
							<th class="px-4 py-3 text-right">Reponer</th>
						{/if}
						<th class="px-4 py-3">Agregado</th>
						{#if data.rol === 'administrador'}
							<th class="px-4 py-3 text-right">Acciones</th>
						{/if}
					</tr>
				</thead>
				<tbody class="divide-y divide-slate-200">
					{#each resultados as producto (producto.id)}
						{@const bultos = completos(producto.stock, producto.unidades_por_bulto)}
						{@const cajas = completos(producto.stock, producto.unidades_por_caja)}
						<tr class="hover:bg-slate-50">
							<td class="px-4 py-3 font-medium text-slate-900">{producto.nombre}</td>
							<td class="px-4 py-3 text-slate-600">{producto.codigo_barra ?? '—'}</td>
							<td class="px-4 py-3 text-right tabular-nums">
								{formatearMoneda(producto.precio)}
							</td>
							<td class="px-4 py-3 text-slate-600">
								<ul class="space-y-0.5 text-xs">
									<li>Unidad: {formatearMoneda(producto.precio)}</li>
									{#if producto.unidades_por_bulto > 1}
										<li>
											Bulto ({producto.unidades_por_bulto} u):
											<span class="tabular-nums">
												{formatearMoneda(precioPresentacion(producto, 'bulto'))}
											</span>
										</li>
									{/if}
									{#if producto.unidades_por_caja > 1}
										<li>
											Caja ({producto.unidades_por_caja} u):
											<span class="tabular-nums">
												{formatearMoneda(precioPresentacion(producto, 'caja'))}
											</span>
										</li>
									{/if}
								</ul>
							</td>
							<td class="px-4 py-3 text-right">
								<p class="text-sm font-semibold text-slate-900 tabular-nums">{producto.stock}</p>
								{#if producto.stock === 0}
									<span
										class="mt-1 inline-flex rounded-full bg-red-100 px-2 py-0.5 text-xs font-medium text-red-700"
									>
										Agotado
									</span>
								{:else if esStockBajo(producto)}
									<span
										class="mt-1 inline-flex rounded-full bg-amber-100 px-2 py-0.5 text-xs font-medium text-amber-700"
									>
										Stock bajo
									</span>
								{/if}
								<p class="mt-1 text-[10px] text-slate-400">
									mínimo {STOCK_MINIMO_POR_DEFECTO}
								</p>
							</td>
							<td class="px-4 py-3 text-right">
								{#if bultos === null}
									<span class="text-slate-400" title="No se vende por bulto">—</span>
								{:else}
									<span
										class="text-sm font-semibold text-slate-900 tabular-nums"
										title={`${bultos * producto.unidades_por_bulto} unidades en ${bultos} bultos`}
									>
										{bultos}
									</span>
								{/if}
							</td>
							<td class="px-4 py-3 text-right">
								{#if cajas === null}
									<span class="text-slate-400" title="No se vende por caja">—</span>
								{:else}
									<span
										class="text-sm font-semibold text-slate-900 tabular-nums"
										title={`${cajas * producto.unidades_por_caja} unidades en ${cajas} cajas`}
									>
										{cajas}
									</span>
								{/if}
							</td>
							{#if data.rol === 'administrador'}
								<td class="px-4 py-3">
									<form
										method="POST"
										action="?/ajustar_stock"
										use:enhance={() =>
											async ({ update }) => {
												await update({ reset: false });
											}}
										class="flex items-center justify-end gap-1"
									>
										<input type="hidden" name="id" value={producto.id} />
										<input type="hidden" name="nombre" value={producto.nombre} />
										<input
											type="number"
											name="cantidad"
											value="1"
											min="1"
											step="1"
											max={reposicion[producto.id] === 'bulto'
												? MAXIMO_BULTOS_POR_OPERACION
												: undefined}
											aria-label={`Cantidad a reponer de ${producto.nombre}`}
											class="w-14 rounded-md border border-slate-300 px-2 py-1 text-right text-xs tabular-nums focus:border-blue-500 focus:outline-none"
										/>
										<select
											name="presentacion"
											value={reposicion[producto.id] ?? 'unidad'}
											onchange={(event) => {
												reposicion[producto.id] = (event.currentTarget as HTMLSelectElement)
													.value as Presentacion;
											}}
											aria-label={`Presentación a reponer de ${producto.nombre}`}
											class="rounded-md border border-slate-300 px-1 py-1 text-xs focus:border-blue-500 focus:outline-none"
										>
											{#each PRESENTACIONES as opcion (opcion.valor)}
												<option value={opcion.valor}>{opcion.etiqueta}</option>
											{/each}
										</select>
										<button
											type="submit"
											class="rounded-md border border-slate-300 px-2 py-1 text-xs text-slate-700 hover:bg-slate-100"
										>
											Sumar
										</button>
									</form>
								</td>
							{/if}
							<td class="px-4 py-3 text-slate-500">{formatearFecha(producto.created_at)}</td>
							{#if data.rol === 'administrador'}
								<td class="px-4 py-3">
									<div class="flex items-center justify-end gap-2">
										<button
											type="button"
											onclick={() => abrirEdicion(producto)}
											class="rounded-md border border-green-600 px-2 py-1 text-xs font-medium text-green-700 hover:bg-green-50"
										>
											Editar
										</button>
										<form
											method="POST"
											action="?/eliminar"
											use:enhance
											onsubmit={(event) => {
												if (!confirm(`¿Eliminar el producto «${producto.nombre}»?`)) {
													event.preventDefault();
												}
											}}
										>
											<input type="hidden" name="id" value={producto.id} />
											<input type="hidden" name="nombre" value={producto.nombre} />
											<button
												type="submit"
												class="rounded-md border border-red-600 px-2 py-1 text-xs font-medium text-red-700 hover:bg-red-50"
											>
												Eliminar
											</button>
										</form>
									</div>
								</td>
							{/if}
						</tr>
					{/each}
				</tbody>
			</table>
		</div>
	{/if}
{/if}
