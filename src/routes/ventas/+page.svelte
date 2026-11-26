<script lang="ts">
	import { enhance } from '$app/forms';
	import { goto } from '$app/navigation';
	import { resolve } from '$app/paths';
	import { MEDIO_CREDITO } from '#lib/creditos.ts';
	import { calcularVes } from '#lib/conversion.ts';
	import {
		formatearBolivares,
		formatearFechaHora,
		formatearMoneda,
		formatearTasa
	} from '#lib/formato.ts';
	import { NEGOCIO } from '#lib/negocio.ts';
	import logoFactura from '#lib/assets/logo-local.jpeg';
	import { etiquetaPresentacionMayor, type PrecioMayor } from '#lib/precios-mayor.ts';
	import type { Producto } from '#lib/productos.ts';
	import {
		etiquetaMedio,
		etiquetaPresentacion,
		MEDIOS_PAGO_FACTURACION,
		medioConTasa,
		PRESENTACIONES,
		unidadesPorPresentacion,
		type Factura,
		type MedioPago,
		type Presentacion,
		type PresentacionVenta
	} from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	interface LineaCarrito {
		clave: string;
		producto_id: string;
		nombre: string;
		presentacion: PresentacionVenta;
		unidades_por_presentacion: number;
		precio: number;
		stock: number;
		cantidad: number;
		precio_mayor_id: string | null;
	}

	let { data, form }: PageProps = $props();

	let busqueda = $state('');
	let carrito = $state<LineaCarrito[]>([]);
	let medio = $state<MedioPago>('efectivo');
	let clienteNombre = $state('');
	let clienteCedula = $state('');
	let clienteId = $state('');
	let fiadoNombre = $state('');
	let fiadoCedula = $state('');
	let fiadoNota = $state('');
	let guardando = $state(false);

	const esFiado = $derived(medio === MEDIO_CREDITO);
	const clienteSeleccionado = $derived(data.clientes.find((c) => c.id === clienteId) ?? null);
	const clienteFaltante = $derived(esFiado && !clienteId && !fiadoNombre.trim());

	const resultados = $derived(
		data.productos.filter((p) => {
			const q = busqueda.trim().toLowerCase();
			if (!q) return true;
			return p.nombre.toLowerCase().includes(q) || (p.codigo_barra ?? '').toLowerCase().includes(q);
		})
	);

	// Precios al mayor que se pueden vender, con su producto. Se muestran en una
	// sección aparte para no mezclarlos con los botones de venta por unidad.
	const preciosMayorDisponibles = $derived(
		resultados.flatMap((producto) =>
			data.preciosMayor
				.filter((precio) => precio.producto_id === producto.id)
				.map((precio) => ({ producto, precio }))
		)
	);

	const total = $derived(carrito.reduce((suma, linea) => suma + linea.precio * linea.cantidad, 0));
	const tasaVenta = $derived(data.tasaVenta?.tasa ?? 0);
	// Vista previa del equivalente en bolívares antes de registrar la venta.
	const totalVes = $derived(
		medioConTasa(medio) && tasaVenta > 0 && total > 0 ? calcularVes(total, tasaVenta) : null
	);
	// El resumen del carrito se expresa en unidades, que es como se controla el stock.
	const cantidadTotal = $derived(
		carrito.reduce((suma, linea) => suma + linea.cantidad * linea.unidades_por_presentacion, 0)
	);
	const itemsJson = $derived(
		JSON.stringify(
			carrito.map((linea) => ({
				producto_id: linea.producto_id,
				cantidad: linea.cantidad,
				presentacion: linea.presentacion,
				precio_mayor_id: linea.precio_mayor_id
			}))
		)
	);

	// Recibo ya registrado: lo arma el servidor con los datos guardados.
	const factura = $derived(
		form && form.exito === true ? (form as { factura: Factura }).factura : null
	);
	const aviso = $derived(
		form && form.exito === true ? (form as { aviso: string | null }).aviso : null
	);

	function imprimir() {
		window.print();
	}

	async function nuevaVenta() {
		const id = data.almacenActual?.id;
		const url = id ? resolve(`/ventas?almacen=${encodeURIComponent(id)}`) : resolve('/ventas');
		await goto(url, { invalidateAll: true });
	}

	function claveLinea(
		productoId: string,
		presentacion: PresentacionVenta,
		precioMayorId: string | null
	): string {
		return `${productoId}:${presentacion}:${precioMayorId ?? 'normal'}`;
	}

	/** Unidades de un producto que ya están en el carrito (sin contar una línea). */
	function unidadesEnCarrito(productoId: string, excepto?: string): number {
		return carrito
			.filter((linea) => linea.producto_id === productoId && linea.clave !== excepto)
			.reduce((suma, linea) => suma + linea.cantidad * linea.unidades_por_presentacion, 0);
	}

	function precioPresentacion(producto: Producto, presentacion: Presentacion): number {
		return producto.precio * unidadesPorPresentacion(producto, presentacion);
	}

	function agregar(producto: Producto, presentacion: Presentacion) {
		const factor = unidadesPorPresentacion(producto, presentacion);
		const clave = claveLinea(producto.id, presentacion, null);
		const linea = carrito.find((item) => item.clave === clave);

		if (linea) {
			const disponibles = linea.stock - unidadesEnCarrito(producto.id, clave);
			if ((linea.cantidad + 1) * factor <= disponibles) linea.cantidad += 1;
			return;
		}

		if (factor > producto.stock - unidadesEnCarrito(producto.id)) return;

		carrito.push({
			clave,
			producto_id: producto.id,
			nombre: producto.nombre,
			presentacion,
			unidades_por_presentacion: factor,
			precio: producto.precio * factor,
			stock: producto.stock,
			cantidad: 1,
			precio_mayor_id: null
		});
	}

	/** Agrega una presentación al mayor con sus propias unidades y precio. */
	function agregarMayor(producto: Producto, precioMayor: PrecioMayor) {
		const factor = Math.max(1, Number(precioMayor.unidades) || 1);
		const clave = claveLinea(producto.id, precioMayor.presentacion, precioMayor.id);
		const linea = carrito.find((item) => item.clave === clave);

		if (linea) {
			const disponibles = linea.stock - unidadesEnCarrito(producto.id, clave);
			if ((linea.cantidad + 1) * factor <= disponibles) linea.cantidad += 1;
			return;
		}

		if (factor > producto.stock - unidadesEnCarrito(producto.id)) return;

		carrito.push({
			clave,
			producto_id: producto.id,
			nombre: producto.nombre,
			presentacion: precioMayor.presentacion,
			unidades_por_presentacion: factor,
			precio: precioMayor.precio,
			stock: producto.stock,
			cantidad: 1,
			precio_mayor_id: precioMayor.id
		});
	}

	function cambiarCantidad(clave: string, delta: number) {
		const linea = carrito.find((item) => item.clave === clave);
		if (!linea) return;

		const nueva = linea.cantidad + delta;
		if (nueva <= 0) {
			quitar(clave);
			return;
		}

		const disponibles = linea.stock - unidadesEnCarrito(linea.producto_id, clave);
		if (nueva * linea.unidades_por_presentacion > disponibles) return;

		linea.cantidad = nueva;
	}

	function quitar(clave: string) {
		carrito = carrito.filter((linea) => linea.clave !== clave);
	}

	/** Cambia el almacén desde el que se vende y recarga el stock disponible. */
	function cambiarAlmacen(evento: Event) {
		const select = evento.currentTarget as HTMLSelectElement;
		select.form?.requestSubmit();
	}
</script>

{#snippet comprobante(doc: Factura)}
	<div
		id="factura-imprimible"
		class="rounded-lg border border-slate-300 bg-white p-6 text-slate-900 shadow-sm"
	>
		<div class="text-center">
			<img
				src={logoFactura}
				alt="Logo de Bodegón Mi Fortaleza"
				class="mx-auto h-20 w-20 rounded-md object-contain"
			/>
			<p class="mt-1 text-lg font-bold tracking-wide uppercase">{NEGOCIO.nombre}</p>
			<p class="mt-1 text-xs text-slate-600">{NEGOCIO.direccion}</p>
		</div>

		<div class="mt-4 space-y-1 border-t border-dashed border-slate-300 pt-3 text-xs text-slate-600">
			<div class="flex justify-between gap-4">
				<span>{doc.esFiado ? 'Fiado' : 'Recibo'}</span>
				<span class="font-semibold text-slate-900">
					N° {doc.esFiado ? 'F-' : ''}{String(doc.numero).padStart(6, '0')}
				</span>
			</div>
			<div class="flex justify-between gap-4">
				<span>Fecha</span>
				<span>{formatearFechaHora(doc.fecha)}</span>
			</div>
			{#if doc.cliente_nombre}
				<div class="flex justify-between gap-4">
					<span>Cliente</span>
					<span class="truncate font-medium text-slate-900">{doc.cliente_nombre}</span>
				</div>
			{/if}
			{#if doc.cliente_cedula}
				<div class="flex justify-between gap-4">
					<span>Cédula</span>
					<span class="tabular-nums">{doc.cliente_cedula}</span>
				</div>
			{/if}
			{#if doc.cajero}
				<div class="flex justify-between gap-4">
					<span>Atendió</span>
					<span class="truncate">{doc.cajero}</span>
				</div>
			{/if}
			{#if doc.almacen}
				<div class="flex justify-between gap-4">
					<span>Almacén</span>
					<span class="truncate">{doc.almacen}</span>
				</div>
			{/if}
			<div class="flex justify-between gap-4">
				<span>Medio de pago</span>
				<span>{etiquetaMedio(doc.medio)}</span>
			</div>
		</div>

		<table class="mt-4 w-full text-sm">
			<thead>
				<tr class="border-y border-slate-300 text-xs tracking-wide text-slate-500 uppercase">
					<th class="py-1.5 text-left font-medium">Cant.</th>
					<th class="py-1.5 text-left font-medium">Producto</th>
					<th class="py-1.5 text-right font-medium">Precio</th>
					<th class="py-1.5 text-right font-medium">Subtotal</th>
				</tr>
			</thead>
			<tbody>
				{#each doc.items as linea, indice (indice)}
					<tr class="border-b border-slate-100">
						<td class="py-1.5 align-top whitespace-nowrap tabular-nums">
							{linea.cantidad}
							{etiquetaPresentacion(linea.presentacion, linea.cantidad)}
							{#if linea.presentacion !== 'unidad'}
								<span class="text-xs text-slate-500">({linea.unidades * linea.cantidad} u)</span>
							{/if}
						</td>
						<td class="py-1.5 align-top">{linea.nombre}</td>
						<td class="py-1.5 text-right align-top whitespace-nowrap tabular-nums">
							{formatearMoneda(linea.precio_unitario)}
						</td>
						<td class="py-1.5 text-right align-top whitespace-nowrap tabular-nums">
							{formatearMoneda(linea.precio_unitario * linea.cantidad)}
						</td>
					</tr>
				{/each}
			</tbody>
		</table>

		<div class="mt-4 flex items-baseline justify-between border-t-2 border-slate-800 pt-3">
			<span class="text-sm font-semibold tracking-wide uppercase">Total</span>
			<span class="text-2xl font-bold tabular-nums">{formatearMoneda(doc.total)}</span>
		</div>

		{#if doc.esFiado}
			<div class="mt-2 flex items-baseline justify-between">
				<span class="text-sm font-semibold tracking-wide text-amber-800 uppercase">
					Saldo pendiente
				</span>
				<span class="text-lg font-bold text-amber-900 tabular-nums">
					{formatearMoneda(doc.saldo ?? doc.total)}
				</span>
			</div>
			{#if doc.nota}
				<p class="mt-2 text-xs text-slate-600">Nota: {doc.nota}</p>
			{/if}
			<p class="mt-2 text-[11px] text-slate-500">
				Este comprobante no es una venta: el monto quedó anotado como deuda del cliente.
			</p>
		{/if}

		{#if doc.total_ves !== null && doc.tasa_venta !== null}
			<div class="mt-2 flex items-baseline justify-between">
				<span class="text-sm font-semibold text-emerald-800 uppercase">Total en bolívares</span>
				<span class="text-xl font-bold text-emerald-900 tabular-nums">
					{formatearBolivares(doc.total_ves)}
				</span>
			</div>
			<p class="mt-1 text-right text-[10px] text-slate-500">
				Tasa de ventas: {formatearTasa(doc.tasa_venta)} COP por bolívar
			</p>
		{/if}

		<p class="mt-6 text-center text-[10px] text-slate-400">
			{doc.esFiado
				? 'Constancia interna de fiado · No es una venta'
				: 'Comprobante no fiscal · Gracias por su compra'}
		</p>
	</div>
{/snippet}

<div class="flex flex-wrap items-center justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Ventas</h1>
		<p class="mt-1 text-sm text-slate-500">
			Armá el carrito, registrá la venta y, si el cliente quiere comprobante, tocá <strong
				class="font-medium text-slate-700">Imprimir recibo</strong
			>. La venta se registra una sola vez.
		</p>
	</div>
</div>

{#if data.almacenActual && data.almacenes.length > 0}
	<form method="GET" class="mt-4 rounded-lg border border-slate-200 bg-white p-4">
		<label class="block text-sm font-medium text-slate-700">
			Almacén desde el que vendés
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
	{#if form.exito && factura}
		<div class="mt-4 rounded-md bg-green-50 px-4 py-3 text-sm text-green-800">
			<p class="font-medium">{form.mensaje}</p>
			<p class="mt-1">
				{#if factura.esFiado}
					El stock ya se descontó y el monto quedó como deuda del cliente. Revisá la vista previa e
					imprimí la constancia si la necesita.
				{:else}
					El stock ya se descontó. Revisá la vista previa e imprimí el recibo si el cliente lo
					necesita.
				{/if}
			</p>
		</div>

		{#if aviso}
			<div
				class="mt-2 rounded-md border border-amber-200 bg-amber-50 px-4 py-3 text-sm text-amber-900"
			>
				{aviso}
			</div>
		{/if}

		<div class="mt-4">
			<h2 class="mb-2 text-sm font-semibold text-slate-700">Vista previa de la factura</h2>
			{@render comprobante(factura)}
		</div>

		<div class="mt-4 flex flex-wrap gap-2">
			<button
				type="button"
				onclick={imprimir}
				class="rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700"
			>
				Imprimir recibo
			</button>
			<button
				type="button"
				onclick={nuevaVenta}
				class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
			>
				Nueva venta
			</button>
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
{:else}
	<div class="mt-6 grid items-start gap-6 lg:grid-cols-[1fr_360px]">
		<div class="space-y-6">
			<section class="rounded-lg border border-slate-200 bg-white">
				<div class="border-b border-slate-200 p-4">
					<label class="block text-sm font-medium text-slate-700">
						Buscar producto
						<input
							type="search"
							placeholder="Nombre o código de barra…"
							bind:value={busqueda}
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						/>
					</label>
				</div>

				{#if data.productos.length === 0}
					<div class="p-8 text-center text-slate-500">
						<p class="font-medium text-slate-700">No hay productos con stock</p>
						<p class="mt-1 text-sm">
							Cargá productos o reponé el stock desde la sección Productos.
						</p>
					</div>
				{:else if resultados.length === 0}
					<div class="p-8 text-center text-slate-500">
						<p>No se encontraron productos que coincidan con «{busqueda}».</p>
					</div>
				{:else}
					<ul class="divide-y divide-slate-200">
						{#each resultados as producto (producto.id)}
							{@const enCarrito = unidadesEnCarrito(producto.id)}
							{@const disponible = producto.stock - enCarrito}
							<li class="px-4 py-3">
								<div class="flex flex-wrap items-center justify-between gap-3">
									<div class="min-w-0">
										<p class="truncate font-medium text-slate-900">{producto.nombre}</p>
										<p class="text-xs text-slate-500">
											{producto.codigo_barra ?? 'Sin código'} · stock {producto.stock} unidades
											{#if data.almacenActual}
												en {data.almacenActual.nombre}
											{/if}
											{#if enCarrito > 0}
												· {enCarrito} en el carrito
											{/if}
										</p>
									</div>
									<div class="flex shrink-0 flex-wrap justify-end gap-1">
										{#each PRESENTACIONES as opcion (opcion.valor)}
											{@const factor = unidadesPorPresentacion(producto, opcion.valor)}
											{#if opcion.valor === 'unidad' || factor > 1}
												<button
													type="button"
													onclick={() => agregar(producto, opcion.valor)}
													disabled={factor > disponible}
													aria-label={`Agregar ${etiquetaPresentacion(opcion.valor)} de ${producto.nombre}`}
													class="rounded-md border border-slate-300 px-2 py-1 text-left text-xs text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-40"
												>
													<span class="block font-medium">{opcion.etiqueta}</span>
													<span class="block tabular-nums">
														{formatearMoneda(precioPresentacion(producto, opcion.valor))}
													</span>
												</button>
											{/if}
										{/each}
									</div>
								</div>
							</li>
						{/each}
					</ul>
				{/if}
			</section>

			<section class="rounded-lg border border-emerald-200 bg-white">
				<div class="border-b border-emerald-100 bg-emerald-50 p-4">
					<h2 class="text-lg font-semibold text-emerald-900">Precios al mayor</h2>
					<p class="mt-1 text-xs text-emerald-800">
						Precios por bulto, caja o bandeja. Se agregan al carrito igual que los demás productos.
					</p>
				</div>

				{#if preciosMayorDisponibles.length === 0}
					<div class="p-6 text-center text-sm text-slate-500">
						{#if busqueda.trim()}
							No hay precios al mayor para «{busqueda}».
						{:else}
							Todavía no hay precios al mayor cargados. El administrador puede cargarlos desde la
							sección Precios al mayor.
						{/if}
					</div>
				{:else}
					<ul class="divide-y divide-slate-200">
						{#each preciosMayorDisponibles as { producto, precio } (precio.id)}
							{@const factor = Math.max(1, Number(precio.unidades) || 1)}
							{@const disponible = producto.stock - unidadesEnCarrito(producto.id)}
							<li class="flex flex-wrap items-center justify-between gap-3 px-4 py-3">
								<div class="min-w-0">
									<p class="truncate font-medium text-slate-900">{producto.nombre}</p>
									<p class="text-xs text-slate-500">
										{etiquetaPresentacionMayor(precio.presentacion)} de
										{factor}
										{factor === 1 ? 'unidad' : 'unidades'} · stock {producto.stock}
										{#if disponible < factor}
											· sin stock suficiente
										{/if}
									</p>
								</div>
								<div class="flex shrink-0 items-center gap-3">
									<span class="text-sm font-semibold text-emerald-800 tabular-nums">
										{formatearMoneda(precio.precio)}
									</span>
									<button
										type="button"
										onclick={() => agregarMayor(producto, precio)}
										disabled={factor > disponible}
										aria-label={`Agregar ${etiquetaPresentacionMayor(precio.presentacion)} de ${producto.nombre} al mayor`}
										class="rounded-md border border-emerald-300 bg-emerald-50 px-3 py-1 text-xs font-medium text-emerald-800 hover:bg-emerald-100 disabled:cursor-not-allowed disabled:opacity-40"
									>
										Agregar
									</button>
								</div>
							</li>
						{/each}
					</ul>
				{/if}
			</section>
		</div>

		<form
			method="POST"
			action="?/registrar&almacen={data.almacenActual?.id ?? ''}"
			use:enhance={() => {
				guardando = true;
				return async ({ update, result }) => {
					guardando = false;
					// No resetear el formulario: el recibo armado por el servidor
					// debe seguir visible después de registrar la venta.
					await update({ reset: false });
					if (result.type === 'success') {
						carrito = [];
						medio = 'efectivo';
						clienteNombre = '';
						clienteCedula = '';
						clienteId = '';
						fiadoNombre = '';
						fiadoCedula = '';
						fiadoNota = '';
					}
				};
			}}
			class="rounded-lg border border-slate-200 bg-white"
		>
			<input type="hidden" name="items" value={itemsJson} />
			<input type="hidden" name="almacen" value={data.almacenActual?.id ?? ''} />

			<div class="border-b border-slate-200 p-4">
				<h2 class="text-lg font-semibold text-slate-900">Carrito</h2>
				<p class="text-xs text-slate-500">
					{cantidadTotal}
					{cantidadTotal === 1 ? 'unidad' : 'unidades'}
				</p>
			</div>

			{#if carrito.length === 0}
				<div class="p-8 text-center text-sm text-slate-500">Todavía no agregaste productos.</div>
			{:else}
				<ul class="divide-y divide-slate-200">
					{#each carrito as linea (linea.clave)}
						{@const disponible = linea.stock - unidadesEnCarrito(linea.producto_id, linea.clave)}
						<li class="p-4">
							<div class="flex items-start justify-between gap-2">
								<div class="min-w-0">
									<p class="truncate text-sm font-medium text-slate-900">{linea.nombre}</p>
									<p class="text-xs text-slate-500">
										{formatearMoneda(linea.precio)} por
										{etiquetaPresentacion(linea.presentacion)} ·
										{linea.cantidad * linea.unidades_por_presentacion}
										{linea.cantidad * linea.unidades_por_presentacion === 1 ? 'unidad' : 'unidades'}
										{#if linea.precio_mayor_id}· al mayor{/if}
									</p>
								</div>
								<button
									type="button"
									onclick={() => quitar(linea.clave)}
									class="text-xs text-red-600 hover:text-red-800"
								>
									Quitar
								</button>
							</div>
							<div class="mt-2 flex items-center justify-between">
								<div class="flex items-center gap-2">
									<button
										type="button"
										onclick={() => cambiarCantidad(linea.clave, -1)}
										aria-label={`Quitar un ${etiquetaPresentacion(linea.presentacion)} de ${linea.nombre}`}
										class="h-7 w-7 rounded-md border border-slate-300 text-sm text-slate-700 hover:bg-slate-100"
									>
										−
									</button>
									<span class="w-8 text-center text-sm font-medium tabular-nums">
										{linea.cantidad}
									</span>
									<button
										type="button"
										onclick={() => cambiarCantidad(linea.clave, 1)}
										disabled={linea.cantidad * linea.unidades_por_presentacion >= disponible}
										aria-label={`Agregar un ${etiquetaPresentacion(linea.presentacion)} de ${linea.nombre}`}
										class="h-7 w-7 rounded-md border border-slate-300 text-sm text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-40"
									>
										+
									</button>
								</div>
								<span class="text-sm font-semibold text-slate-900 tabular-nums">
									{formatearMoneda(linea.precio * linea.cantidad)}
								</span>
							</div>
						</li>
					{/each}
				</ul>
			{/if}

			<div class="space-y-4 border-t border-slate-200 p-4">
				<label class="block text-sm font-medium text-slate-700">
					Medio de pago
					<select
						name="medio"
						bind:value={medio}
						class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					>
						{#each MEDIOS_PAGO_FACTURACION as opcion (opcion.valor)}
							<option value={opcion.valor}>{opcion.etiqueta}</option>
						{/each}
					</select>
				</label>

				{#if esFiado}
					<div class="rounded-md border border-amber-200 bg-amber-50 p-3">
						<p class="text-xs font-semibold tracking-wide text-amber-800 uppercase">
							Cliente (obligatorio para fiar)
						</p>
						<p class="mt-1 text-xs text-amber-900">
							El monto no se suma a las ventas: queda como deuda del cliente y descuenta el stock
							igual que una venta.
						</p>
					</div>

					<label class="block text-sm font-medium text-slate-700">
						Cliente existente
						<select
							name="cliente_id"
							bind:value={clienteId}
							disabled={!!fiadoNombre.trim()}
							required={esFiado && !fiadoNombre.trim()}
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none disabled:bg-slate-100"
						>
							<option value="">Elegí un cliente…</option>
							{#each data.clientes as cliente (cliente.id)}
								<option value={cliente.id}>
									{cliente.nombre}{cliente.cedula ? ` · ${cliente.cedula}` : ''}
								</option>
							{/each}
						</select>
					</label>

					{#if clienteSeleccionado}
						<p class="text-xs text-slate-500">
							{clienteSeleccionado.limite_credito === null
								? 'Sin límite de crédito'
								: `Límite de crédito: ${formatearMoneda(clienteSeleccionado.limite_credito)}`}
						</p>
					{/if}

					<div class="grid gap-3 sm:grid-cols-2">
						<label class="block text-sm font-medium text-slate-700">
							O ingresá un cliente nuevo
							<input
								type="text"
								name="fiado_cliente_nombre"
								bind:value={fiadoNombre}
								maxlength="120"
								placeholder="Nombre del cliente nuevo"
								disabled={!!clienteId}
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm font-normal focus:border-blue-500 focus:outline-none disabled:bg-slate-100"
							/>
						</label>
						<label class="block text-sm font-medium text-slate-700">
							Cédula del nuevo cliente
							<input
								type="text"
								name="fiado_cliente_cedula"
								bind:value={fiadoCedula}
								maxlength="40"
								placeholder="Opcional"
								disabled={!!clienteId}
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm font-normal focus:border-blue-500 focus:outline-none disabled:bg-slate-100"
							/>
						</label>
					</div>

					<label class="block text-sm font-medium text-slate-700">
						Nota del fiado (opcional)
						<input
							type="text"
							name="fiado_nota"
							bind:value={fiadoNota}
							maxlength="200"
							placeholder="Ej.: se lleva para la casa"
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm font-normal focus:border-blue-500 focus:outline-none"
						/>
					</label>

					{#if data.clientesError}
						<p class="text-[11px] text-amber-700">{data.clientesError}</p>
					{/if}
					{#if data.clientes.length === 0 && !data.clientesError}
						<p class="text-[11px] text-slate-500">
							Todavía no hay clientes: ingresá el nombre en el campo «Cliente nuevo».
						</p>
					{/if}
				{:else}
					<div class="border-t border-slate-200 pt-4">
						<p class="mb-2 text-xs font-semibold tracking-wide text-slate-500 uppercase">
							Datos del cliente (opcional)
						</p>
						<div class="grid gap-3 sm:grid-cols-2">
							<label class="block text-sm font-medium text-slate-700">
								Nombre
								<input
									type="text"
									name="cliente_nombre"
									bind:value={clienteNombre}
									maxlength="120"
									placeholder="Nombre del cliente"
									class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm font-normal focus:border-blue-500 focus:outline-none"
								/>
							</label>
							<label class="block text-sm font-medium text-slate-700">
								Cédula
								<input
									type="text"
									name="cliente_cedula"
									bind:value={clienteCedula}
									maxlength="40"
									placeholder="Número de cédula"
									class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm font-normal focus:border-blue-500 focus:outline-none"
								/>
							</label>
						</div>
					</div>
				{/if}

				<div class="border-t border-slate-200 pt-4">
					<div class="flex items-center justify-between">
						<span class="text-sm font-medium text-slate-700">Total</span>
						<span class="text-xl font-bold text-slate-900 tabular-nums">
							{formatearMoneda(total)}
						</span>
					</div>
					{#if totalVes !== null}
						<div class="mt-2 flex items-center justify-between">
							<span class="text-xs font-medium text-emerald-800">Equivalente en bolívares</span>
							<span class="text-base font-semibold text-emerald-900 tabular-nums">
								{formatearBolivares(totalVes)}
							</span>
						</div>
						<p class="mt-1 text-right text-[11px] text-slate-500">
							{formatearMoneda(total)} ÷ {formatearTasa(tasaVenta)} COP por bolívar
						</p>
					{:else if medioConTasa(medio)}
						<p class="mt-2 text-[11px] text-amber-700">
							No hay tasa de ventas cargada para hoy. Se factura igual y el recibo muestra solo
							pesos.
						</p>
					{/if}
				</div>

				<button
					type="submit"
					disabled={carrito.length === 0 || guardando || clienteFaltante}
					class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
				>
					{guardando ? 'Registrando…' : esFiado ? 'Registrar fiado' : 'Registrar venta'}
				</button>
			</div>
		</form>
	</div>
{/if}
