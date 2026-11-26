<script lang="ts">
	import { enhance } from '$app/forms';
	import { resolve } from '$app/paths';
	import { formatearFechaHora, formatearMoneda } from '#lib/formato.ts';
	import {
		etiquetaTipoSalida,
		gastosEnEfectivo,
		TIPOS_SALIDA,
		valorConsumoInterno,
		type TipoSalida
	} from '#lib/salidas.ts';
	import {
		etiquetaMedio,
		etiquetaPresentacion,
		MEDIOS_PAGO_SALIDA,
		PRESENTACIONES,
		unidadesPorPresentacion,
		type MedioPago,
		type Presentacion
	} from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	interface LineaConsumo {
		clave: string;
		producto_id: string;
		nombre: string;
		presentacion: Presentacion;
		factor: number;
		cantidad: number;
		stock: number;
		precio: number;
	}

	type FiltroSalidas = 'todas' | 'gasto' | 'consumo';

	const FILTROS: { valor: FiltroSalidas; etiqueta: string }[] = [
		{ valor: 'todas', etiqueta: 'Todas' },
		{ valor: 'gasto', etiqueta: 'Gastos' },
		{ valor: 'consumo', etiqueta: 'Consumo interno' }
	];

	let { data, form }: PageProps = $props();

	let tipo = $state<TipoSalida>('gasto');
	let nota = $state('');
	let monto = $state<number | ''>('');
	let medio = $state<MedioPago>('efectivo');
	let lineas = $state<LineaConsumo[]>([]);
	let productoId = $state('');
	let presentacion = $state<Presentacion>('unidad');
	let cantidad = $state<number>(1);
	let guardando = $state(false);
	let filtro = $state<FiltroSalidas>('todas');
	let busqueda = $state('');

	const producto = $derived(data.productos.find((item) => item.id === productoId) ?? null);
	const factor = $derived(producto ? unidadesPorPresentacion(producto, presentacion) : 1);
	const unidadesAgregar = $derived(Math.max(1, Number(cantidad) || 1) * factor);

	/** Unidades de un producto que ya están en las líneas (sin contar una línea). */
	function unidadesEnLineas(idProducto: string, excepto?: string): number {
		return lineas
			.filter((linea) => linea.producto_id === idProducto && linea.clave !== excepto)
			.reduce((suma, linea) => suma + linea.factor * linea.cantidad, 0);
	}

	const stockRestante = $derived(
		producto ? Math.max(0, producto.stock - unidadesEnLineas(producto.id)) : 0
	);

	const puedeAgregar = $derived(
		producto !== null &&
			Number.isInteger(cantidad) &&
			cantidad > 0 &&
			unidadesAgregar <= stockRestante
	);

	const unidadesConsumo = $derived(
		lineas.reduce((suma, linea) => suma + linea.factor * linea.cantidad, 0)
	);
	const valorConsumo = $derived(
		lineas.reduce((suma, linea) => suma + linea.precio * linea.cantidad, 0)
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

	const puedeEnviar = $derived(
		nota.trim().length > 0 &&
			(tipo === 'gasto' ? typeof monto === 'number' && monto > 0 : lineas.length > 0)
	);

	const gastosAbiertos = $derived(gastosEnEfectivo(data.salidasAbiertas));
	const consumoAbierto = $derived(valorConsumoInterno(data.salidasAbiertas));
	const gastosHistorial = $derived(gastosEnEfectivo(data.salidas));
	const consumoHistorial = $derived(valorConsumoInterno(data.salidas));

	const salidasFiltradas = $derived.by(() => {
		const texto = busqueda.trim().toLowerCase();
		return data.salidas.filter((salida) => {
			if (filtro !== 'todas' && salida.tipo !== filtro) return false;
			if (!texto) return true;
			return (
				salida.nota.toLowerCase().includes(texto) ||
				(salida.nombre_producto ?? '').toLowerCase().includes(texto) ||
				(salida.usuario_email ?? '').toLowerCase().includes(texto)
			);
		});
	});

	function nombreAlmacen(id: string | null): string | null {
		if (!id) return null;
		return data.almacenes.find((almacen) => almacen.id === id)?.nombre ?? null;
	}

	function cambiarAlmacen(evento: Event) {
		const select = evento.currentTarget as HTMLSelectElement;
		select.form?.requestSubmit();
	}

	function cambiarProducto(evento: Event) {
		const select = evento.currentTarget as HTMLSelectElement;
		productoId = select.value;
		presentacion = 'unidad';
		cantidad = 1;
	}

	/** Pasa el producto elegido a la lista del consumo interno. */
	function agregarConsumo() {
		if (!producto || !puedeAgregar) return;

		const clave = `${producto.id}:${presentacion}`;
		const existente = lineas.find((linea) => linea.clave === clave);
		const cantidadNueva = Math.max(1, Number(cantidad) || 1);

		if (existente) {
			existente.cantidad += cantidadNueva;
		} else {
			lineas.push({
				clave,
				producto_id: producto.id,
				nombre: producto.nombre,
				presentacion,
				factor,
				cantidad: cantidadNueva,
				stock: producto.stock,
				precio: producto.precio * factor
			});
		}

		productoId = '';
		presentacion = 'unidad';
		cantidad = 1;
	}

	function cambiarCantidadLinea(clave: string, delta: number) {
		const linea = lineas.find((item) => item.clave === clave);
		if (!linea) return;

		const nueva = linea.cantidad + delta;
		if (nueva <= 0) {
			quitarLinea(clave);
			return;
		}

		const disponibles = linea.stock - unidadesEnLineas(linea.producto_id, clave);
		if (nueva * linea.factor > disponibles) return;

		linea.cantidad = nueva;
	}

	function quitarLinea(clave: string) {
		lineas = lineas.filter((linea) => linea.clave !== clave);
	}
</script>

<div class="flex flex-wrap items-center justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">
			{data.puedeRegistrar ? 'Salidas de caja' : 'Salidas de caja registradas'}
		</h1>
		<p class="mt-1 text-sm text-slate-500">
			{data.puedeRegistrar
				? 'Registrá pagos o gastos del local y los productos que retiraron los dueños o el personal. Toda salida necesita una nota con el detalle.'
				: 'Historial de gastos y consumos internos reportados por la caja, con el comentario de cada movimiento.'}
		</p>
	</div>
	<a
		href={resolve('/cierre-caja')}
		class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
	>
		{data.puedeRegistrar ? 'Ir al cierre de caja' : 'Ver cierres de caja'}
	</a>
</div>

{#if data.almacenActual && data.almacenes.length > 0 && data.puedeRegistrar}
	<form method="GET" class="mt-4 rounded-lg border border-slate-200 bg-white p-4">
		<label class="block text-sm font-medium text-slate-700">
			Almacén del que se retiran los productos
			<select
				name="almacen"
				value={data.almacenActual.id}
				onchange={cambiarAlmacen}
				class="mt-1 w-full max-w-md rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
			>
				{#each data.almacenes as almacen (almacen.id)}
					<option value={almacen.id}>{almacen.nombre}</option>
				{/each}
			</select>
		</label>
	</form>
{/if}

{#if form}
	{#if form.exito}
		<div class="mt-4 rounded-md bg-green-50 px-4 py-3 text-sm text-green-800">
			{form.mensaje}
		</div>
	{:else}
		<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">{form.error}</div>
	{/if}
{/if}

{#if data.error}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
		<strong class="font-semibold">Error al cargar las salidas:</strong>
		{data.error}
	</div>
{:else}
	<div
		class="mt-6 grid items-start gap-6 {data.puedeRegistrar
			? 'lg:grid-cols-[minmax(0,1fr)_420px]'
			: ''}"
	>
		{#if data.puedeRegistrar}
			<form
				method="POST"
				action="?/registrar"
				use:enhance={() => {
					guardando = true;
					return async ({ update, result }) => {
						guardando = false;
						// reset: false evita que el formulario pierda el tipo elegido;
						// los campos se limpian a mano cuando el registro fue exitoso.
						await update({ reset: false });
						if (result.type === 'success') {
							nota = '';
							monto = '';
							medio = 'efectivo';
							lineas = [];
							productoId = '';
							presentacion = 'unidad';
							cantidad = 1;
						}
					};
				}}
				class="rounded-lg border border-slate-200 bg-white"
			>
				<input type="hidden" name="tipo" value={tipo} />
				<input type="hidden" name="almacen" value={data.almacenActual?.id ?? ''} />
				<input type="hidden" name="items" value={itemsJson} />

				<div class="border-b border-slate-200 p-4">
					<h2 class="text-lg font-semibold text-slate-900">Nueva salida</h2>
					<p class="text-xs text-slate-500">Elegí qué tipo de salida vas a registrar.</p>
				</div>

				<div class="space-y-4 p-4">
					<div class="grid gap-2 sm:grid-cols-2">
						{#each TIPOS_SALIDA as opcion (opcion.valor)}
							<button
								type="button"
								onclick={() => (tipo = opcion.valor)}
								aria-pressed={tipo === opcion.valor}
								class="rounded-md border px-3 py-2 text-left text-sm transition-colors {tipo ===
								opcion.valor
									? 'border-blue-500 bg-blue-50 text-blue-900'
									: 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'}"
							>
								<span class="block font-semibold">{opcion.etiqueta}</span>
								<span class="mt-0.5 block text-xs font-normal text-slate-500">
									{opcion.descripcion}
								</span>
							</button>
						{/each}
					</div>

					{#if tipo === 'gasto'}
						<div class="grid gap-3 sm:grid-cols-2">
							<label class="block text-sm font-medium text-slate-700">
								Monto del gasto
								<input
									type="number"
									name="monto"
									required
									min="1"
									step="1"
									placeholder="0"
									bind:value={monto}
									class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
								/>
							</label>
							<label class="block text-sm font-medium text-slate-700">
								Medio de pago
								<select
									name="medio"
									bind:value={medio}
									class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
								>
									{#each MEDIOS_PAGO_SALIDA as opcion (opcion.valor)}
										<option value={opcion.valor}>{opcion.etiqueta}</option>
									{/each}
								</select>
							</label>
						</div>
						<p class="text-xs text-slate-500">
							Los gastos en efectivo se descuentan del total al cerrar la caja.
						</p>
					{:else if data.productos.length === 0}
						<div class="rounded-md bg-amber-50 px-4 py-3 text-sm text-amber-900">
							No hay productos con stock en {data.almacenActual?.nombre ?? 'este almacén'}. Cambiá
							de almacén o reponé stock desde Productos.
						</div>
					{:else}
						<div class="space-y-3 rounded-md border border-slate-200 p-3">
							<p class="text-sm font-semibold text-slate-900">Productos que se retiran</p>

							<label class="block text-sm font-medium text-slate-700">
								Producto
								<select
									value={productoId}
									onchange={cambiarProducto}
									class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
								>
									<option value="">Elegí un producto…</option>
									{#each data.productos as item (item.id)}
										<option value={item.id}>
											{item.nombre} · {item.stock}
											{item.stock === 1 ? 'unidad' : 'unidades'}
										</option>
									{/each}
								</select>
							</label>

							<div class="grid gap-3 sm:grid-cols-[minmax(0,1fr)_100px_auto]">
								<label class="block text-sm font-medium text-slate-700">
									Presentación
									<select
										bind:value={presentacion}
										disabled={!producto}
										class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none disabled:bg-slate-100"
									>
										{#each PRESENTACIONES as opcion (opcion.valor)}
											{@const factorOpcion = producto
												? unidadesPorPresentacion(producto, opcion.valor)
												: 1}
											{#if opcion.valor === 'unidad' || factorOpcion > 1}
												<option value={opcion.valor}>
													{opcion.etiqueta} ({factorOpcion}
													{factorOpcion === 1 ? 'unidad' : 'unidades'})
												</option>
											{/if}
										{/each}
									</select>
								</label>
								<label class="block text-sm font-medium text-slate-700">
									Cantidad
									<input
										type="number"
										min="1"
										step="1"
										bind:value={cantidad}
										class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
									/>
								</label>
								<button
									type="button"
									onclick={agregarConsumo}
									disabled={!puedeAgregar}
									class="mt-6 h-[38px] rounded-md bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-700 disabled:cursor-not-allowed disabled:opacity-50"
								>
									Agregar
								</button>
							</div>

							{#if producto}
								<p
									class="text-xs {unidadesAgregar > stockRestante
										? 'text-red-600'
										: 'text-slate-500'}"
								>
									Agrega {unidadesAgregar}
									{unidadesAgregar === 1 ? 'unidad' : 'unidades'} · stock disponible {stockRestante}
									{#if unidadesAgregar > stockRestante}
										· no alcanza el stock
									{/if}
								</p>
							{/if}

							{#if lineas.length === 0}
								<p class="rounded-md bg-slate-50 px-3 py-2 text-xs text-slate-500">
									Todavía no agregaste productos. Podés retirar varios en un mismo consumo interno.
								</p>
							{:else}
								<ul class="divide-y divide-slate-200 border-t border-slate-200">
									{#each lineas as linea (linea.clave)}
										<li class="flex items-start justify-between gap-3 py-2">
											<div class="min-w-0">
												<p class="text-sm font-medium text-slate-900">{linea.nombre}</p>
												<p class="text-xs text-slate-500">
													{linea.cantidad}
													{etiquetaPresentacion(linea.presentacion, linea.cantidad)} ·
													{linea.factor * linea.cantidad}
													{linea.factor * linea.cantidad === 1 ? 'unidad' : 'unidades'} ·
													{formatearMoneda(linea.precio * linea.cantidad)} valor ref.
												</p>
											</div>
											<div class="flex shrink-0 items-center gap-1">
												<button
													type="button"
													onclick={() => cambiarCantidadLinea(linea.clave, -1)}
													class="h-7 w-7 rounded-md border border-slate-300 text-sm text-slate-600 hover:bg-slate-100"
													aria-label="Quitar una unidad"
												>
													−
												</button>
												<span class="w-7 text-center text-sm font-semibold tabular-nums">
													{linea.cantidad}
												</span>
												<button
													type="button"
													onclick={() => cambiarCantidadLinea(linea.clave, 1)}
													class="h-7 w-7 rounded-md border border-slate-300 text-sm text-slate-600 hover:bg-slate-100"
													aria-label="Agregar una unidad"
												>
													+
												</button>
												<button
													type="button"
													onclick={() => quitarLinea(linea.clave)}
													class="ml-1 rounded-md px-2 py-1 text-xs font-medium text-red-600 hover:bg-red-50"
												>
													Quitar
												</button>
											</div>
										</li>
									{/each}
								</ul>
								<p class="text-xs font-medium text-slate-600">
									{lineas.length}
									{lineas.length === 1 ? 'producto' : 'productos'} · {unidadesConsumo}
									{unidadesConsumo === 1 ? 'unidad' : 'unidades'} · valor de referencia
									{formatearMoneda(valorConsumo)} (no afecta la caja)
								</p>
							{/if}
						</div>
					{/if}

					<label class="block text-sm font-medium text-slate-700">
						Nota / comentario
						<textarea
							name="nota"
							required
							rows="3"
							bind:value={nota}
							placeholder={tipo === 'gasto'
								? 'Ej: pago de hielo, propina del repartidor, gasto de limpieza…'
								: 'Ej: la dueña retiró un cartón de huevos y un fresco; el hijo del dueño sacó dos refrescos…'}
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						></textarea>
					</label>

					<button
						type="submit"
						disabled={!puedeEnviar || guardando}
						class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
					>
						{guardando
							? 'Registrando…'
							: tipo === 'gasto'
								? 'Registrar gasto'
								: 'Registrar consumo interno'}
					</button>
				</div>
			</form>
		{/if}

		<div class="space-y-6">
			{#if data.puedeRegistrar}
				<section class="rounded-lg border border-slate-200 bg-white p-4">
					<h2 class="text-lg font-semibold text-slate-900">Caja abierta</h2>
					<p class="text-xs text-slate-500">Salidas registradas desde el último cierre.</p>
					<div class="mt-3 grid gap-3 sm:grid-cols-2">
						<div class="rounded-md bg-amber-50 p-3">
							<p class="text-xs font-medium tracking-wide text-amber-800 uppercase">
								Gastos en efectivo
							</p>
							<p class="mt-1 text-xl font-bold text-amber-900 tabular-nums">
								{formatearMoneda(gastosAbiertos)}
							</p>
						</div>
						<div class="rounded-md bg-emerald-50 p-3">
							<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">
								Consumo interno
							</p>
							<p class="mt-1 text-xl font-bold text-emerald-900 tabular-nums">
								{formatearMoneda(consumoAbierto)}
							</p>
							<p class="text-[10px] text-emerald-700">Valor de referencia</p>
						</div>
					</div>
				</section>
			{:else}
				<section class="rounded-lg border border-slate-200 bg-white p-4">
					<h2 class="text-lg font-semibold text-slate-900">Resumen del historial</h2>
					<p class="text-xs text-slate-500">
						{data.salidas.length}
						{data.salidas.length === 1 ? 'movimiento' : 'movimientos'} en total.
					</p>
					<div class="mt-3 grid gap-3 sm:grid-cols-3">
						<div class="rounded-md bg-slate-50 p-3">
							<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Salidas</p>
							<p class="mt-1 text-xl font-bold text-slate-900 tabular-nums">
								{data.salidas.length}
							</p>
						</div>
						<div class="rounded-md bg-amber-50 p-3">
							<p class="text-xs font-medium tracking-wide text-amber-800 uppercase">Gastos</p>
							<p class="mt-1 text-xl font-bold text-amber-900 tabular-nums">
								{formatearMoneda(gastosHistorial)}
							</p>
						</div>
						<div class="rounded-md bg-emerald-50 p-3">
							<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">
								Consumo interno
							</p>
							<p class="mt-1 text-xl font-bold text-emerald-900 tabular-nums">
								{formatearMoneda(consumoHistorial)}
							</p>
							<p class="text-[10px] text-emerald-700">Valor de referencia</p>
						</div>
					</div>
				</section>
			{/if}

			<section class="rounded-lg border border-slate-200 bg-white">
				<div class="border-b border-slate-200 p-4">
					<h2 class="text-lg font-semibold text-slate-900">
						{data.puedeRegistrar ? 'Últimas salidas' : 'Todos los movimientos'}
					</h2>
					<p class="text-xs text-slate-500">
						{data.puedeRegistrar
							? 'Las más recientes primero.'
							: 'Incluye los comentarios de la caja.'}
					</p>

					<div class="mt-3 flex flex-wrap items-center gap-2">
						<div class="flex flex-wrap gap-1">
							{#each FILTROS as opcion (opcion.valor)}
								<button
									type="button"
									onclick={() => (filtro = opcion.valor)}
									class="rounded-full px-3 py-1 text-xs font-medium {filtro === opcion.valor
										? 'bg-slate-900 text-white'
										: 'border border-slate-300 text-slate-600 hover:bg-slate-100'}"
								>
									{opcion.etiqueta}
								</button>
							{/each}
						</div>
						<input
							type="search"
							bind:value={busqueda}
							placeholder="Buscar por comentario o producto…"
							class="ml-auto w-full max-w-xs rounded-md border border-slate-300 px-3 py-1.5 text-sm focus:border-blue-500 focus:outline-none"
						/>
					</div>
				</div>

				{#if salidasFiltradas.length === 0}
					<div class="p-8 text-center text-sm text-slate-500">
						{data.salidas.length === 0
							? 'Todavía no hay salidas de caja registradas.'
							: 'No hay salidas que coincidan con el filtro.'}
					</div>
				{:else}
					<ul class="divide-y divide-slate-200">
						{#each salidasFiltradas as salida (salida.id)}
							<li class="p-4">
								<div class="flex items-start justify-between gap-3">
									<div class="min-w-0">
										<span
											class="inline-block rounded-full px-2 py-0.5 text-[10px] font-semibold {salida.tipo ===
											'gasto'
												? 'bg-amber-100 text-amber-800'
												: 'bg-emerald-100 text-emerald-800'}"
										>
											{etiquetaTipoSalida(salida.tipo)}
										</span>
										{#if salida.cierre_id}
											<span
												class="ml-1 inline-block rounded-full bg-slate-100 px-2 py-0.5 text-[10px] font-semibold text-slate-600"
											>
												Cierre #{String(salida.cierre_id).padStart(6, '0')}
											</span>
										{:else}
											<span
												class="ml-1 inline-block rounded-full bg-blue-50 px-2 py-0.5 text-[10px] font-semibold text-blue-700"
											>
												Abierta
											</span>
										{/if}
										<p class="mt-1 text-sm font-medium text-slate-900">{salida.nota}</p>
										<p class="mt-0.5 text-xs text-slate-500">
											{formatearFechaHora(salida.fecha)}
											· {salida.usuario_email ?? '—'}
											{#if nombreAlmacen(salida.almacen_id)}
												· {nombreAlmacen(salida.almacen_id)}
											{/if}
										</p>
										<p class="mt-0.5 text-xs text-slate-500">
											{#if salida.tipo === 'gasto'}
												{etiquetaMedio(salida.medio_pago ?? 'efectivo')}
											{:else}
												{salida.cantidad}
												{etiquetaPresentacion(
													salida.presentacion ?? 'unidad',
													salida.cantidad ?? 1
												)} de {salida.nombre_producto ?? 'producto eliminado'}
												({salida.unidades} unidades)
											{/if}
										</p>
									</div>
									<span
										class="shrink-0 text-right text-sm font-semibold tabular-nums {salida.tipo ===
										'gasto'
											? 'text-amber-800'
											: 'text-emerald-800'}"
									>
										{formatearMoneda(salida.monto)}
										{#if salida.tipo === 'consumo'}
											<span class="block text-[10px] font-normal text-slate-500"> Valor ref. </span>
										{/if}
									</span>
								</div>
							</li>
						{/each}
					</ul>
				{/if}
			</section>
		</div>
	</div>
{/if}
