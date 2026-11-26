<script lang="ts">
	import { resolve } from '$app/paths';
	import { formatearFechaHora, formatearMoneda } from '#lib/formato.ts';
	import { etiquetaMedio, etiquetaPresentacion } from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	let { data, form }: PageProps = $props();

	// El parámetro ?cliente=… abre el detalle desde un enlace; al hacer clic en
	// la tabla se abre el mismo panel sin recargar. `null` significa cerrado,
	// `undefined` que todavía no se tocó nada y debe respetarse el parámetro.
	let seleccionLocal = $state<string | null | undefined>(undefined);
	const clienteActivo = $derived(
		seleccionLocal === undefined ? (data.clienteSeleccionado ?? null) : seleccionLocal
	);

	const cliente = $derived(data.clientes.find((item) => item.id === clienteActivo) ?? null);
	const fiadosCliente = $derived(data.fiados.filter((fiado) => fiado.cliente_id === clienteActivo));
	const abonosCliente = $derived(data.abonos.filter((abono) => abono.cliente_id === clienteActivo));
	const abonadoCliente = $derived(abonosCliente.reduce((suma, abono) => suma + abono.monto, 0));

	// El detalle se muestra como una lista plana de productos: cada fila lleva
	// la fecha/hora del fiado al que pertenece y su precio.
	const productosLlevados = $derived(
		fiadosCliente
			.flatMap((fiado) =>
				fiado.items.map((item) => ({
					...item,
					fecha: fiado.fecha,
					fiadoId: fiado.id
				}))
			)
			.sort((a, b) => b.fecha.localeCompare(a.fecha))
	);

	function actualizarUrl(id: string | null) {
		if (typeof window === 'undefined') return;
		const url = new URL(window.location.href);
		if (id) url.searchParams.set('cliente', id);
		else url.searchParams.delete('cliente');
		history.replaceState(history.state, '', url);
	}

	function abrirCliente(id: string) {
		seleccionLocal = id;
		actualizarUrl(id);
	}

	function cerrarDetalle() {
		seleccionLocal = null;
		actualizarUrl(null);
	}
</script>

<svelte:window
	onkeydown={(evento) => {
		if (evento.key === 'Escape' && clienteActivo) cerrarDetalle();
	}}
/>

<div class="flex flex-wrap items-end justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Cuentas por cobrar</h1>
		<p class="mt-1 text-sm text-slate-500">
			{#if data.esAdmin}
				Clientes registrados por la caja, sus deudas y abonos. Podés consultarlos y fijarles el
				límite de crédito. Los fiados no se cuentan como ventas.
			{:else}
				Registrá clientes y abonos, y consultá las deudas pendientes. Los fiados no se cuentan como
				ventas.
			{/if}
		</p>
	</div>
	<a
		href={resolve('/ventas')}
		class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
	>
		Ir a vender
	</a>
</div>

{#if form && !form.exito}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">{form.error}</div>
{:else if form && form.exito}
	<div class="mt-4 rounded-md bg-green-50 px-4 py-3 text-sm text-green-800">
		{form.mensaje}
	</div>
{/if}

{#if data.error}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
		<strong class="font-semibold">No se pudieron cargar las cuentas:</strong>
		{data.error}
	</div>
{:else}
	<div class="mt-6 grid gap-4 sm:grid-cols-3">
		<div class="rounded-lg border border-slate-200 bg-white p-4">
			<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Total por cobrar</p>
			<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
				{formatearMoneda(data.totalDeuda)}
			</p>
		</div>
		<div class="rounded-lg border border-slate-200 bg-white p-4">
			<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Clientes con deuda</p>
			<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">{data.conDeuda}</p>
		</div>
		<div class="rounded-lg border border-slate-200 bg-white p-4">
			<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Abonos registrados</p>
			<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
				{formatearMoneda(data.totalAbonado)}
			</p>
		</div>
	</div>

	<section class="mt-6 rounded-lg border border-slate-200 bg-white">
		<div class="border-b border-slate-200 p-4">
			<h2 class="text-lg font-semibold text-slate-900">Clientes y límites de crédito</h2>
			<p class="mt-1 text-xs text-slate-500">
				Un cliente sin límite puede fiar libremente. Tocá el nombre para ver qué se llevó y quién
				abonó.
			</p>
		</div>

		{#if data.clientes.length === 0}
			<div class="p-8 text-center text-sm text-slate-500">
				{#if data.esAdmin}
					Todavía no hay clientes registrados por la caja. Se crean al registrar un fiado en Ventas
					o desde el formulario de caja.
				{:else}
					Todavía no hay clientes. Creá uno desde el formulario de abajo o al registrar un fiado en
					Ventas.
				{/if}
			</div>
		{:else}
			<div class="overflow-x-auto">
				<table class="w-full text-left text-sm">
					<thead
						class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
					>
						<tr>
							<th class="px-4 py-3">Cliente</th>
							<th class="px-4 py-3">Cédula</th>
							<th class="px-4 py-3 text-right">Deuda</th>
							<th class="px-4 py-3 text-right">Límite</th>
							<th class="px-4 py-3">Estado</th>
							{#if data.esAdmin}<th class="px-4 py-3">Editar</th>{/if}
						</tr>
					</thead>
					<tbody class="divide-y divide-slate-200">
						{#each data.clientes as item (item.id)}
							<tr class="hover:bg-slate-50">
								<td class="px-4 py-3">
									<button
										type="button"
										onclick={() => abrirCliente(item.id)}
										class="font-medium text-blue-700 hover:text-blue-900 hover:underline"
									>
										{item.nombre}
									</button>
								</td>
								<td class="px-4 py-3 text-slate-600">{item.cedula ?? '—'}</td>
								<td
									class="px-4 py-3 text-right font-semibold tabular-nums {item.deuda > 0
										? 'text-amber-800'
										: 'text-slate-600'}"
								>
									{item.deuda > 0 ? formatearMoneda(item.deuda) : '—'}
								</td>
								<td class="px-4 py-3 text-right whitespace-nowrap text-slate-600 tabular-nums">
									{item.limite_credito === null
										? 'Sin límite'
										: formatearMoneda(item.limite_credito)}
								</td>
								<td class="px-4 py-3">
									<span
										class="rounded-full px-2 py-0.5 text-[10px] font-semibold {item.activo
											? 'bg-emerald-100 text-emerald-800'
											: 'bg-slate-100 text-slate-600'}"
									>
										{item.activo ? 'Activo' : 'Inactivo'}
									</span>
								</td>
								{#if data.esAdmin}
									<td class="px-4 py-3">
										<form
											method="POST"
											action="?/guardar_cliente"
											class="flex flex-wrap items-center gap-2"
										>
											<input type="hidden" name="cliente_id" value={item.id} />
											<input
												type="text"
												name="limite_credito"
												value={item.limite_credito === null ? '' : String(item.limite_credito)}
												placeholder="Sin límite"
												aria-label={`Límite de crédito de ${item.nombre}`}
												class="w-28 rounded-md border border-slate-300 px-2 py-1 text-xs focus:border-blue-500 focus:outline-none"
											/>
											<label class="flex items-center gap-1 text-xs text-slate-600">
												<input
													type="checkbox"
													name="activo"
													checked={item.activo}
													class="h-3.5 w-3.5"
												/>
												Activo
											</label>
											<button
												type="submit"
												class="rounded-md border border-blue-300 px-2 py-1 text-xs font-medium text-blue-800 hover:bg-blue-50"
											>
												Guardar
											</button>
										</form>
									</td>
								{/if}
							</tr>
						{/each}
					</tbody>
				</table>
			</div>
		{/if}
	</section>

	<!-- Registrar clientes y abonos es tarea de caja; el administrador solo consulta y fija límites. -->
	{#if !data.esAdmin}
		<section class="mt-6 grid gap-6 lg:grid-cols-2">
			<form method="POST" action="?/abonar" class="rounded-lg border border-slate-200 bg-white p-5">
				<h2 class="text-lg font-semibold text-slate-900">Registrar abono</h2>
				<p class="mt-1 text-xs text-slate-500">
					El abono descuenta la deuda del cliente y se suma al cierre de caja.
				</p>

				<div class="mt-4 space-y-3">
					<label class="block text-sm font-medium text-slate-700">
						Cliente
						<select
							name="cliente_id"
							value={clienteActivo ?? data.clienteSeleccionado ?? ''}
							required
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						>
							<option value="">Elegí un cliente…</option>
							{#each data.clientes as item (item.id)}
								<option value={item.id}>{item.nombre}</option>
							{/each}
						</select>
					</label>
					<div class="grid gap-3 sm:grid-cols-2">
						<label class="block text-sm font-medium text-slate-700">
							Monto
							<input
								type="text"
								name="monto"
								inputmode="decimal"
								placeholder="Ej.: 50000"
								required
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
							/>
						</label>
						<label class="block text-sm font-medium text-slate-700">
							Medio de pago
							<select
								name="medio_pago"
								value="efectivo"
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
							>
								{#each data.mediosPago as medio (medio.valor)}
									<option value={medio.valor}>{medio.etiqueta}</option>
								{/each}
							</select>
						</label>
					</div>
					<label class="block text-sm font-medium text-slate-700">
						Nota (opcional)
						<input
							type="text"
							name="nota"
							maxlength="200"
							placeholder="Ej.: abono en efectivo"
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						/>
					</label>
					<button
						type="submit"
						class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700"
					>
						Registrar abono
					</button>
				</div>
			</form>

			<form
				method="POST"
				action="?/crear_cliente"
				class="rounded-lg border border-slate-200 bg-white p-5"
			>
				<h2 class="text-lg font-semibold text-slate-900">Nuevo cliente</h2>
				<p class="mt-1 text-xs text-slate-500">
					Arranca sin límite de crédito; podés fijarle uno en la tabla de clientes.
				</p>
				<div class="mt-4 space-y-3">
					<label class="block text-sm font-medium text-slate-700">
						Nombre
						<input
							type="text"
							name="nombre"
							maxlength="120"
							required
							placeholder="Nombre del cliente"
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						/>
					</label>
					<label class="block text-sm font-medium text-slate-700">
						Cédula (opcional)
						<input
							type="text"
							name="cedula"
							maxlength="40"
							placeholder="Número de cédula"
							class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
						/>
					</label>
					<button
						type="submit"
						class="w-full rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
					>
						Agregar cliente
					</button>
				</div>
			</form>
		</section>
	{/if}
{/if}

{#if clienteActivo && cliente}
	<div class="modal-backdrop fixed inset-0 z-50 flex items-center justify-center p-4">
		<button
			type="button"
			class="modal-cortina absolute inset-0 bg-slate-900/50"
			aria-label="Cerrar detalle del cliente"
			onclick={cerrarDetalle}
		></button>
		<div
			class="modal-panel relative z-10 flex max-h-[90vh] w-full max-w-3xl flex-col overflow-hidden rounded-lg bg-white shadow-xl"
			role="dialog"
			aria-modal="true"
			aria-labelledby="titulo-detalle-cliente"
		>
			<div
				class="modal-header flex items-start justify-between gap-4 border-b border-slate-200 bg-slate-50 p-4"
			>
				<div>
					<h2 id="titulo-detalle-cliente" class="text-lg font-semibold text-slate-900">
						{cliente.nombre}
					</h2>
					<p class="mt-0.5 text-xs text-slate-500">
						{cliente.cedula ? `Cédula ${cliente.cedula} · ` : ''}
						{cliente.limite_credito === null
							? 'Sin límite de crédito'
							: `Límite ${formatearMoneda(cliente.limite_credito)}`}
					</p>
				</div>
				<button
					type="button"
					onclick={cerrarDetalle}
					aria-label="Cerrar detalle"
					class="modal-cerrar rounded-md p-1 text-slate-500 hover:bg-slate-200 hover:text-slate-800"
				>
					✕
				</button>
			</div>

			<div class="modal-contenido overflow-y-auto p-4">
				<div class="grid gap-3 sm:grid-cols-3">
					<div class="resumen-card resumen-deuda rounded-md bg-amber-50 p-3">
						<p class="text-xs font-medium tracking-wide text-amber-800 uppercase">Deuda actual</p>
						<p class="mt-1 text-lg font-bold text-amber-900 tabular-nums">
							{formatearMoneda(cliente.deuda)}
						</p>
					</div>
					<div class="resumen-card resumen-abono rounded-md bg-emerald-50 p-3">
						<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">
							Total abonado
						</p>
						<p class="mt-1 text-lg font-bold text-emerald-900 tabular-nums">
							{formatearMoneda(abonadoCliente)}
						</p>
					</div>
					<div class="resumen-card resumen-movimientos rounded-md bg-slate-50 p-3">
						<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Movimientos</p>
						<p class="mt-1 text-lg font-bold text-slate-900 tabular-nums">
							{fiadosCliente.length} fiados · {abonosCliente.length} abonos
						</p>
					</div>
				</div>

				<h3 class="titulo-seccion mt-6 text-sm font-semibold text-slate-900">
					Productos que se llevó
					<span class="ml-1 text-xs font-normal text-slate-500">
						({productosLlevados.length})
					</span>
				</h3>
				{#if productosLlevados.length === 0}
					<div
						data-icono="🧾"
						class="estado-vacio mt-2 rounded-lg border border-dashed border-slate-300 bg-white p-6 text-center text-sm text-slate-500"
					>
						Este cliente no tiene fiados registrados.
					</div>
				{:else}
					<ul
						class="lista-movimientos mt-2 divide-y divide-slate-100 rounded-md border border-slate-200 bg-white"
					>
						{#each productosLlevados as producto, indice (`${producto.fiadoId}-${indice}`)}
							<li class="fila-producto grid gap-1 px-3 py-2 text-sm sm:grid-cols-[1fr_auto]">
								<div class="min-w-0">
									<p class="font-medium text-slate-800">
										{producto.cantidad}
										{etiquetaPresentacion(producto.presentacion, producto.cantidad)} de {producto.nombre}
									</p>
									<p class="mt-0.5 text-xs text-slate-500">
										{formatearFechaHora(producto.fecha)} · F-{producto.fiadoId}
									</p>
								</div>
								<div class="text-right">
									<p class="font-semibold text-slate-900 tabular-nums">
										{formatearMoneda(producto.precio_unitario * producto.cantidad)}
									</p>
									{#if producto.cantidad !== 1}
										<p class="text-xs text-slate-500 tabular-nums">
											{formatearMoneda(producto.precio_unitario)} c/u
										</p>
									{/if}
								</div>
							</li>
						{/each}
					</ul>
				{/if}

				<h3 class="titulo-seccion mt-6 text-sm font-semibold text-slate-900">
					Abonos que realizó
					<span class="ml-1 text-xs font-normal text-slate-500">
						({abonosCliente.length})
					</span>
				</h3>
				{#if abonosCliente.length === 0}
					<div
						data-icono="💰"
						class="estado-vacio mt-2 rounded-lg border border-dashed border-slate-300 bg-white p-6 text-center text-sm text-slate-500"
					>
						Este cliente todavía no hizo abonos.
					</div>
				{:else}
					<ul
						class="lista-movimientos mt-2 divide-y divide-slate-100 rounded-md border border-slate-200 bg-white"
					>
						{#each abonosCliente as abono (abono.id)}
							<li class="movimiento-abono grid gap-1 px-3 py-2 text-sm sm:grid-cols-[1fr_auto]">
								<div class="min-w-0">
									<p class="text-xs text-slate-500">
										{formatearFechaHora(abono.fecha)}
									</p>
									<p class="mt-0.5 text-xs text-slate-500">
										{etiquetaMedio(abono.medio_pago)} · Registró {abono.usuario_email ?? '—'}
									</p>
								</div>
								<p class="text-right font-semibold text-emerald-800 tabular-nums">
									+{formatearMoneda(abono.monto)}
								</p>
								{#if abono.nota || abono.cierre_id}
									<p class="text-xs text-slate-500 sm:col-span-2">
										{#if abono.nota}Nota: {abono.nota} ·
										{/if}
										{#if abono.cierre_id}
											Cierre #{String(abono.cierre_id).padStart(6, '0')}
										{:else}
											<span class="text-blue-700">Pendiente de cierre</span>
										{/if}
									</p>
								{/if}
							</li>
						{/each}
					</ul>
				{/if}
			</div>

			<div
				class="modal-footer flex flex-wrap items-center justify-between gap-3 border-t border-slate-200 bg-slate-50 p-3"
			>
				<div>
					<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Total que debe</p>
					<p class="mt-0.5 text-xl font-bold text-amber-800 tabular-nums">
						{formatearMoneda(cliente.deuda)}
					</p>
				</div>
				<button
					type="button"
					onclick={cerrarDetalle}
					class="boton-cerrar-modal rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-white"
				>
					Cerrar
				</button>
			</div>
		</div>
	</div>
{/if}

<style>
	/* Estilo del detalle flotante: solo clases locales, sin cambios de lógica. */
	.modal-backdrop {
		backdrop-filter: blur(3px);
		background:
			radial-gradient(circle at 50% 0%, rgba(30, 58, 138, 0.35), transparent 60%),
			rgba(15, 23, 42, 0.55);
		animation: cortina-aparecer 160ms ease-out both;
	}

	.modal-cortina {
		cursor: default;
	}

	.modal-panel {
		border: 1px solid rgba(148, 163, 184, 0.35);
		border-radius: 18px;
		box-shadow:
			0 30px 70px -20px rgba(15, 23, 42, 0.45),
			0 8px 20px -8px rgba(15, 23, 42, 0.25);
		animation: panel-aparecer 200ms cubic-bezier(0.2, 0.8, 0.2, 1) both;
	}

	.modal-header {
		position: relative;
		overflow: hidden;
		background: linear-gradient(120deg, #0c3b89 0%, #157a42 55%, #029261 100%);
	}

	.modal-header::after {
		content: '';
		position: absolute;
		inset: 0;
		pointer-events: none;
		background: radial-gradient(circle at 85% -20%, rgba(255, 255, 255, 0.25), transparent 55%);
	}

	.modal-header > * {
		position: relative;
		z-index: 1;
	}

	.modal-header h2 {
		color: #fff;
		font-size: 1.25rem;
		letter-spacing: -0.01em;
	}

	.modal-header p {
		color: rgba(236, 249, 243, 0.88);
	}

	.modal-cerrar {
		display: grid;
		place-items: center;
		width: 2rem;
		height: 2rem;
		border: 1px solid rgba(255, 255, 255, 0.25);
		border-radius: 9999px;
		color: #fff;
		font-size: 0.875rem;
		line-height: 1;
		transition:
			background-color 150ms ease,
			transform 150ms ease;
	}

	.modal-cerrar:hover {
		background: rgba(255, 255, 255, 0.18);
		transform: rotate(90deg);
	}

	.modal-cerrar:focus-visible {
		outline: 2px solid #fff;
		outline-offset: 2px;
	}

	.modal-contenido {
		scrollbar-width: thin;
		scrollbar-color: #cbd5e1 transparent;
	}

	.modal-contenido::-webkit-scrollbar {
		width: 8px;
	}

	.modal-contenido::-webkit-scrollbar-thumb {
		background: #cbd5e1;
		border: 2px solid #fff;
		border-radius: 9999px;
	}

	.resumen-card {
		position: relative;
		overflow: hidden;
		border: 1px solid rgba(226, 232, 240, 0.9);
		border-radius: 12px;
		box-shadow: 0 1px 2px rgba(15, 23, 42, 0.04);
	}

	.resumen-card::before {
		content: '';
		position: absolute;
		inset: 0 auto 0 0;
		width: 3px;
	}

	.resumen-deuda::before {
		background: #f26d20;
	}

	.resumen-abono::before {
		background: #029261;
	}

	.resumen-movimientos::before {
		background: #0c3b89;
	}

	.titulo-seccion {
		display: flex;
		align-items: center;
		gap: 0.5rem;
		letter-spacing: -0.01em;
	}

	.titulo-seccion::before {
		content: '';
		width: 4px;
		height: 1rem;
		border-radius: 9999px;
		background: #0c3b89;
	}

	.estado-vacio {
		background-image: linear-gradient(180deg, #f7f8f6, #fff);
	}

	.estado-vacio::before {
		content: attr(data-icono);
		display: block;
		margin-bottom: 0.25rem;
		font-size: 1.5rem;
		line-height: 1;
	}

	.fila-producto {
		border-radius: 6px;
	}

	.fila-producto:hover {
		background: #f7f8f6;
	}

	.movimiento-abono {
		box-shadow: inset 3px 0 0 #029261;
	}

	.modal-footer {
		background: linear-gradient(180deg, #f7f8f6, #e7e9e6);
	}

	.boton-cerrar-modal {
		transition:
			background-color 150ms ease,
			border-color 150ms ease,
			box-shadow 150ms ease;
	}

	.boton-cerrar-modal:hover {
		border-color: #a06009;
		box-shadow: 0 2px 6px rgba(6, 27, 61, 0.08);
	}

	@keyframes cortina-aparecer {
		from {
			opacity: 0;
		}
		to {
			opacity: 1;
		}
	}

	@keyframes panel-aparecer {
		from {
			opacity: 0;
			transform: translateY(12px) scale(0.98);
		}
		to {
			opacity: 1;
			transform: translateY(0) scale(1);
		}
	}

	@media (prefers-reduced-motion: reduce) {
		.modal-backdrop,
		.modal-panel {
			animation: none;
		}

		.modal-cerrar,
		.boton-cerrar-modal {
			transition: none;
		}
	}
</style>
