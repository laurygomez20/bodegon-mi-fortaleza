<script lang="ts">
	import { enhance } from '$app/forms';
	import {
		almacenCentral,
		claveExistencia,
		etiquetaDia,
		puestos,
		stockEnAlmacen,
		type Almacen
	} from '#lib/almacenes.ts';
	import { formatearFechaHora } from '#lib/formato.ts';
	import {
		etiquetaPresentacion,
		PRESENTACIONES,
		unidadesPorPresentacion,
		type Presentacion
	} from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	interface LineaMovimiento {
		clave: string;
		producto_id: string;
		nombre: string;
		presentacion: Presentacion;
		cantidad: number;
		unidades: number;
	}

	let { data, form }: PageProps = $props();

	let modo = $state<'salida' | 'devolucion'>('salida');
	let puestoSeleccionado = $state<string | null>(null);
	let productoId = $state('');
	let presentacion = $state<Presentacion>('unidad');
	let cantidad = $state(1);
	let lineas = $state<LineaMovimiento[]>([]);
	let guardando = $state(false);

	const central = $derived(almacenCentral(data.almacenes));
	const listaPuestos = $derived(puestos(data.almacenes));
	const puestoId = $derived(
		listaPuestos.some((almacen) => almacen.id === puestoSeleccionado)
			? (puestoSeleccionado ?? '')
			: (listaPuestos[0]?.id ?? '')
	);
	const origen = $derived(
		modo === 'salida' ? central : (listaPuestos.find((almacen) => almacen.id === puestoId) ?? null)
	);
	const destino = $derived(
		modo === 'salida' ? (listaPuestos.find((almacen) => almacen.id === puestoId) ?? null) : central
	);
	const existencias = $derived(
		new Map(
			data.existencias.map((fila) => [
				claveExistencia(fila.almacen_id, fila.producto_id),
				fila.stock
			])
		)
	);
	const productosOrdenados = $derived(
		[...data.productos].sort((a, b) => a.nombre.localeCompare(b.nombre))
	);
	const itemsJson = $derived(
		JSON.stringify(
			lineas.map((linea) => ({
				producto_id: linea.producto_id,
				cantidad: linea.cantidad,
				presentacion: linea.presentacion
			}))
		)
	);
	const productoElegido = $derived(data.productos.find((p) => p.id === productoId) ?? null);
	const factorElegido = $derived(
		productoElegido ? unidadesPorPresentacion(productoElegido, presentacion) : 1
	);

	// Si el producto elegido no se vende por la presentación seleccionada,
	// se vuelve a unidad.
	$effect(() => {
		if (
			productoElegido &&
			presentacion !== 'unidad' &&
			unidadesPorPresentacion(productoElegido, presentacion) <= 1
		) {
			presentacion = 'unidad';
		}
	});

	function stockEn(almacen: Almacen | null, idProducto: string): number {
		if (!almacen) return 0;
		const producto = data.productos.find((p) => p.id === idProducto);
		if (!producto) return 0;
		return stockEnAlmacen(producto, almacen, existencias);
	}

	/** Unidades del producto en el origen que todavía no están en el movimiento. */
	function disponible(idProducto: string): number {
		const total = stockEn(origen, idProducto);
		const enLineas = lineas
			.filter((linea) => linea.producto_id === idProducto)
			.reduce((suma, linea) => suma + linea.unidades, 0);
		return Math.max(0, total - enLineas);
	}

	const puedeAgregar = $derived(
		Boolean(
			productoElegido &&
			origen &&
			Number.isInteger(cantidad) &&
			cantidad > 0 &&
			cantidad * factorElegido <= disponible(productoId)
		)
	);

	function totalPorAlmacen(almacen: Almacen): number {
		return data.productos.reduce(
			(suma, producto) => suma + stockEnAlmacen(producto, almacen, existencias),
			0
		);
	}

	function agregar() {
		const producto = productoElegido;
		if (!producto || !origen) return;
		if (!Number.isInteger(cantidad) || cantidad <= 0) return;

		const factor = unidadesPorPresentacion(producto, presentacion);
		const unidades = cantidad * factor;
		if (unidades > disponible(producto.id)) return;

		const clave = `${producto.id}:${presentacion}`;
		const existente = lineas.find((linea) => linea.clave === clave);

		if (existente) {
			existente.cantidad += cantidad;
			existente.unidades += unidades;
		} else {
			lineas.push({
				clave,
				producto_id: producto.id,
				nombre: producto.nombre,
				presentacion,
				cantidad,
				unidades
			});
		}

		productoId = '';
		presentacion = 'unidad';
		cantidad = 1;
	}

	function quitar(clave: string) {
		lineas = lineas.filter((linea) => linea.clave !== clave);
	}

	function cambiarModo(nuevo: 'salida' | 'devolucion') {
		modo = nuevo;
		lineas = [];
		productoId = '';
	}

	function cambiarPuesto(evento: Event) {
		const select = evento.currentTarget as HTMLSelectElement;
		puestoSeleccionado = select.value;
		lineas = [];
		productoId = '';
	}
</script>

<div class="flex flex-wrap items-center justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Almacenes y transferencias</h1>
		<p class="mt-1 text-sm text-slate-500">
			Inventario de la sede principal y de los puestos ambulantes, con salidas semanales y
			devolución de sobrantes.
		</p>
	</div>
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
		<strong class="font-semibold">No se pudieron cargar los almacenes:</strong>
		{data.error}
	</div>
{:else}
	<div class="mt-6 grid gap-4 sm:grid-cols-3">
		{#each data.almacenes as almacen (almacen.id)}
			<div class="rounded-lg border border-slate-200 bg-white p-4">
				<p class="text-sm font-semibold text-slate-900">{almacen.nombre}</p>
				<p class="mt-0.5 text-xs text-slate-500">
					{#if almacen.tipo === 'central'}
						Sede principal
					{:else}
						Puesto ambulante{#if etiquetaDia(almacen.dia)}
							· {etiquetaDia(almacen.dia)}
						{/if}
					{/if}
				</p>
				<p class="mt-3 text-2xl font-bold text-slate-900 tabular-nums">
					{totalPorAlmacen(almacen)}
					<span class="text-xs font-normal text-slate-500">unidades</span>
				</p>
			</div>
		{/each}
	</div>

	{#if data.rol === 'administrador'}
		<section class="mt-8 rounded-lg border border-slate-200 bg-white p-4">
			<div class="flex flex-wrap items-center justify-between gap-3">
				<div>
					<h2 class="text-lg font-semibold text-slate-900">Movimientos de stock</h2>
					<p class="mt-0.5 text-xs text-slate-500">
						La salida descuenta de la sede principal y suma al puesto. La devolución hace el camino
						inverso.
					</p>
				</div>
				<div class="flex rounded-md bg-slate-100 p-1">
					<button
						type="button"
						onclick={() => cambiarModo('salida')}
						class="rounded px-3 py-1 text-sm font-medium {modo === 'salida'
							? 'bg-white text-slate-900 shadow-sm'
							: 'text-slate-600 hover:text-slate-900'}"
					>
						Salida a puesto
					</button>
					<button
						type="button"
						onclick={() => cambiarModo('devolucion')}
						class="rounded px-3 py-1 text-sm font-medium {modo === 'devolucion'
							? 'bg-white text-slate-900 shadow-sm'
							: 'text-slate-600 hover:text-slate-900'}"
					>
						Devolución de sobrantes
					</button>
				</div>
			</div>

			{#if !central || listaPuestos.length === 0}
				<p class="mt-4 rounded-md bg-amber-50 px-4 py-3 text-sm text-amber-900">
					Faltan almacenes configurados. Ejecutá supabase/correcciones.sql para crear la sede
					principal y los puestos.
				</p>
			{:else}
				<form
					method="POST"
					action="?/transferir"
					use:enhance={() => {
						guardando = true;
						return async ({ update, result }) => {
							guardando = false;
							await update({ reset: result.type === 'success' });
							if (result.type === 'success') {
								lineas = [];
								productoId = '';
								presentacion = 'unidad';
								cantidad = 1;
							}
						};
					}}
					class="mt-4 space-y-4"
				>
					<input type="hidden" name="tipo" value={modo} />
					<input type="hidden" name="almacen" value={puestoId} />
					<input type="hidden" name="items" value={itemsJson} />

					<div class="grid gap-4 sm:grid-cols-2">
						<label class="block text-sm font-medium text-slate-700">
							Puesto ambulante
							<select
								value={puestoId}
								onchange={cambiarPuesto}
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
							>
								{#each listaPuestos as puesto (puesto.id)}
									<option value={puesto.id}>{puesto.nombre}</option>
								{/each}
							</select>
						</label>
						<div class="rounded-md bg-slate-50 px-3 py-2 text-sm text-slate-600">
							{#if modo === 'salida'}
								Sale de <strong class="text-slate-900">{central.nombre}</strong>
								hacia <strong class="text-slate-900">{destino?.nombre}</strong>.
							{:else}
								Vuelve de <strong class="text-slate-900">{origen?.nombre}</strong>
								a <strong class="text-slate-900">{central.nombre}</strong>.
							{/if}
						</div>
					</div>

					<div class="rounded-md border border-slate-200 p-3">
						<div class="grid items-end gap-3 sm:grid-cols-[minmax(0,1fr)_auto_auto_auto]">
							<label class="block text-sm font-medium text-slate-700">
								Producto
								<select
									bind:value={productoId}
									class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
								>
									<option value="">Elegí un producto…</option>
									{#each productosOrdenados as producto (producto.id)}
										{@const enOrigen = stockEn(origen, producto.id)}
										<option value={producto.id} disabled={enOrigen <= 0}>
											{producto.nombre} ({enOrigen} u)
										</option>
									{/each}
								</select>
							</label>
							<label class="block text-sm font-medium text-slate-700">
								Presentación
								<select
									bind:value={presentacion}
									class="mt-1 rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
								>
									{#each PRESENTACIONES as opcion (opcion.valor)}
										{#if opcion.valor === 'unidad' || (productoElegido && unidadesPorPresentacion(productoElegido, opcion.valor) > 1)}
											<option value={opcion.valor}>
												{opcion.etiqueta}
												{#if productoElegido}
													({unidadesPorPresentacion(productoElegido, opcion.valor)}
													u)
												{/if}
											</option>
										{/if}
									{/each}
								</select>
							</label>
							<label class="block text-sm font-medium text-slate-700">
								Cantidad
								<input
									type="number"
									bind:value={cantidad}
									min="1"
									step="1"
									class="mt-1 w-24 rounded-md border border-slate-300 px-3 py-2 text-right text-sm tabular-nums focus:border-blue-500 focus:outline-none"
								/>
							</label>
							<button
								type="button"
								onclick={agregar}
								disabled={!puedeAgregar}
								class="rounded-md border border-slate-300 px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-40"
							>
								Agregar
							</button>
						</div>
						<p class="mt-2 text-xs text-slate-500">
							{#if productoElegido && origen}
								Disponible en {origen.nombre}: <strong>{disponible(productoId)}</strong> unidades
								{#if cantidad * factorElegido > disponible(productoId)}
									· no alcanza para esa cantidad.
								{/if}
							{:else}
								Elegí un producto y la cantidad a mover.
							{/if}
						</p>
					</div>

					{#if lineas.length > 0}
						<div class="overflow-x-auto rounded-md border border-slate-200">
							<table class="w-full text-left text-sm">
								<thead
									class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
								>
									<tr>
										<th class="px-3 py-2">Producto</th>
										<th class="px-3 py-2">Presentación</th>
										<th class="px-3 py-2 text-right">Cantidad</th>
										<th class="px-3 py-2 text-right">Unidades</th>
										<th class="px-3 py-2"></th>
									</tr>
								</thead>
								<tbody class="divide-y divide-slate-200">
									{#each lineas as linea (linea.clave)}
										<tr>
											<td class="px-3 py-2 text-slate-900">{linea.nombre}</td>
											<td class="px-3 py-2 text-slate-600">
												{etiquetaPresentacion(linea.presentacion, linea.cantidad)}
											</td>
											<td class="px-3 py-2 text-right tabular-nums">{linea.cantidad}</td>
											<td class="px-3 py-2 text-right tabular-nums">{linea.unidades}</td>
											<td class="px-3 py-2 text-right">
												<button
													type="button"
													onclick={() => quitar(linea.clave)}
													class="text-xs text-red-600 hover:text-red-800"
												>
													Quitar
												</button>
											</td>
										</tr>
									{/each}
								</tbody>
							</table>
						</div>
					{/if}

					<label class="block text-sm font-medium text-slate-700">
						Nota (opcional)
						<input
							type="text"
							name="nota"
							placeholder="Ej.: mercancía para el sábado"
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						/>
					</label>

					<button
						type="submit"
						disabled={lineas.length === 0 || guardando}
						class="rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
					>
						{guardando
							? 'Guardando…'
							: modo === 'salida'
								? 'Registrar salida'
								: 'Registrar devolución'}
					</button>
				</form>
			{/if}
		</section>
	{/if}

	<section class="mt-8">
		<h2 class="text-lg font-semibold text-slate-900">Stock por almacén</h2>
		{#if data.productos.length === 0}
			<div
				class="mt-3 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
			>
				Todavía no hay productos cargados.
			</div>
		{:else}
			<div class="mt-3 overflow-x-auto rounded-lg border border-slate-200 bg-white">
				<table class="w-full text-left text-sm">
					<thead
						class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
					>
						<tr>
							<th class="px-4 py-3">Producto</th>
							{#each data.almacenes as almacen (almacen.id)}
								<th class="px-4 py-3 text-right">
									{almacen.tipo === 'central' ? 'Central' : almacen.nombre}
								</th>
							{/each}
							<th class="px-4 py-3 text-right">Total</th>
						</tr>
					</thead>
					<tbody class="divide-y divide-slate-200">
						{#each productosOrdenados as producto (producto.id)}
							<tr class="hover:bg-slate-50">
								<td class="px-4 py-3 font-medium text-slate-900">{producto.nombre}</td>
								{#each data.almacenes as almacen (almacen.id)}
									{@const stock = stockEnAlmacen(producto, almacen, existencias)}
									<td
										class="px-4 py-3 text-right tabular-nums {stock === 0
											? 'text-slate-400'
											: 'text-slate-900'}"
									>
										{stock}
									</td>
								{/each}
								<td class="px-4 py-3 text-right font-semibold text-slate-900 tabular-nums">
									{data.almacenes.reduce(
										(suma, almacen) => suma + stockEnAlmacen(producto, almacen, existencias),
										0
									)}
								</td>
							</tr>
						{/each}
					</tbody>
				</table>
			</div>
		{/if}
	</section>

	{#if data.historial.length > 0}
		<section class="mt-8">
			<h2 class="text-lg font-semibold text-slate-900">Últimos movimientos</h2>
			<div class="mt-3 overflow-x-auto rounded-lg border border-slate-200 bg-white">
				<table class="w-full text-left text-sm">
					<thead
						class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
					>
						<tr>
							<th class="px-4 py-3">Fecha</th>
							<th class="px-4 py-3">Tipo</th>
							<th class="px-4 py-3">Recorrido</th>
							<th class="px-4 py-3 text-right">Unidades</th>
							<th class="px-4 py-3">Detalle</th>
							<th class="px-4 py-3">Usuario</th>
						</tr>
					</thead>
					<tbody class="divide-y divide-slate-200">
						{#each data.historial as movimiento (movimiento.id)}
							{@const colores =
								movimiento.tipo === 'salida'
									? 'bg-blue-100 text-blue-700'
									: movimiento.tipo === 'devolucion'
										? 'bg-green-100 text-green-700'
										: 'bg-slate-100 text-slate-600'}
							<tr class="align-top hover:bg-slate-50">
								<td class="px-4 py-3 whitespace-nowrap text-slate-600">
									{formatearFechaHora(movimiento.fecha)}
								</td>
								<td class="px-4 py-3">
									<span class="rounded-full px-2 py-0.5 text-xs font-medium {colores}">
										{movimiento.tipo === 'salida'
											? 'Salida'
											: movimiento.tipo === 'devolucion'
												? 'Devolución'
												: 'Traslado'}
									</span>
								</td>
								<td class="px-4 py-3 text-slate-600">
									{movimiento.origen} → {movimiento.destino}
								</td>
								<td class="px-4 py-3 text-right font-medium text-slate-900 tabular-nums">
									{movimiento.total_unidades}
								</td>
								<td class="px-4 py-3 text-slate-600">
									{movimiento.items
										.map((item) => `${item.nombre} (${item.cantidad} × ${item.unidades} u)`)
										.join(', ')}
									{#if movimiento.nota}
										<p class="mt-1 text-xs text-slate-500">{movimiento.nota}</p>
									{/if}
								</td>
								<td class="px-4 py-3 text-slate-500">{movimiento.usuario_email ?? '—'}</td>
							</tr>
						{/each}
					</tbody>
				</table>
			</div>
		</section>
	{/if}
{/if}
