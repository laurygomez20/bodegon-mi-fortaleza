<script lang="ts">
	import { enhance } from '$app/forms';
	import { resolve } from '$app/paths';
	import { calcularCop, numero } from '#lib/conversion.ts';
	import {
		formatearBolivares,
		formatearFechaHora,
		formatearMoneda,
		formatearTasa
	} from '#lib/formato.ts';
	import type { PageProps } from './$types';

	let { data, form }: PageProps = $props();

	let tasaTexto = $state('');
	let tasaVentaTexto = $state('');
	let montoTexto = $state('');
	let guardandoTasa = $state(false);
	let guardandoTasaVenta = $state(false);
	let guardando = $state(false);

	const tasaIngresada = $derived(numero(tasaTexto));
	const tasaVentaIngresada = $derived(numero(tasaVentaTexto));
	const montoVes = $derived(numero(montoTexto));
	const tasaVigente = $derived(data.tasa?.tasa ?? 0);
	const montoCop = $derived(calcularCop(montoVes, tasaVigente));
	const puedeRegistrar = $derived(montoVes > 0 && tasaVigente > 0);

	const totalVes = $derived(data.conversiones.reduce((suma, item) => suma + item.monto_ves, 0));
	const totalCop = $derived(data.conversiones.reduce((suma, item) => suma + item.monto_cop, 0));
</script>

<div class="flex flex-wrap items-center justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Cambio de moneda</h1>
		<p class="mt-1 text-sm text-slate-500">
			{#if data.esAdmin}
				Cargá las tasas del día y revisá los cambios que registró la caja.
			{:else}
				Escribí cuántos bolívares recibiste y el sistema calcula los pesos con la tasa del día. Ese
				equivalente se descuenta al cerrar la caja para que cuadre el efectivo.
			{/if}
		</p>
	</div>
	<a
		href={resolve('/cierre-caja')}
		class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
	>
		Ver cierre de caja
	</a>
</div>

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
		<strong class="font-semibold">Error al cargar el cambio de moneda:</strong>
		{data.error}
	</div>
{:else}
	<div class="mt-6 grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_380px]">
		<div class="space-y-6">
			<section class="rounded-lg border border-slate-200 bg-white p-4">
				<div class="flex flex-wrap items-start justify-between gap-3">
					<div>
						<h2 class="text-lg font-semibold text-slate-900">Tasa del día</h2>
						<p class="text-xs text-slate-500">
							Vigente para el {data.fechaHoy} (hora de Venezuela).
						</p>
					</div>
					<span class="rounded-full bg-blue-50 px-3 py-1 text-xs font-semibold text-blue-700">
						{#if data.tasa}
							{formatearTasa(data.tasa.tasa)} COP / Bs
						{:else}
							Sin tasa cargada
						{/if}
					</span>
				</div>

				{#if data.tasa}
					<p class="mt-3 text-xs text-slate-500">
						Cargada por {data.tasa.registrado_email ?? '—'} ·
						{formatearFechaHora(data.tasa.actualizado_en)}
					</p>
				{/if}

				{#if data.esAdmin}
					<form
						method="POST"
						action="?/guardar_tasa"
						use:enhance={() => {
							guardandoTasa = true;
							return async ({ update }) => {
								guardandoTasa = false;
								await update({ reset: false });
							};
						}}
						class="mt-4 flex flex-wrap items-end gap-3 border-t border-slate-200 pt-4"
					>
						<label class="min-w-[180px] flex-1 text-sm font-medium text-slate-700">
							Tasa de cambio (COP por bolívar)
							<input
								type="text"
								name="tasa"
								inputmode="decimal"
								required
								bind:value={tasaTexto}
								placeholder="Ej: 38,5"
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
							/>
						</label>
						<button
							type="submit"
							disabled={guardandoTasa || !(tasaIngresada > 0)}
							class="h-[38px] rounded-md bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-700 disabled:cursor-not-allowed disabled:opacity-50"
						>
							{guardandoTasa ? 'Guardando…' : 'Guardar tasa del día'}
						</button>
					</form>
					<p class="mt-2 text-xs text-slate-500">
						Si ya había una tasa cargada, se reemplaza para este día. Los cambios ya registrados
						conservan la tasa con la que se hicieron.
					</p>
				{:else}
					<p class="mt-3 text-xs text-slate-500">Solo el administrador puede cambiar la tasa.</p>
				{/if}
			</section>

			<section class="rounded-lg border border-slate-200 bg-white p-4">
				<div class="flex flex-wrap items-start justify-between gap-3">
					<div>
						<h2 class="text-lg font-semibold text-slate-900">Tasa de ventas</h2>
						<p class="text-xs text-slate-500">
							Se usa al facturar con tarjeta, transferencia o pago móvil: el total en pesos se
							divide por esta tasa para mostrar el equivalente en bolívares. Es independiente de la
							tasa de cambio.
						</p>
					</div>
					<span class="rounded-full bg-emerald-50 px-3 py-1 text-xs font-semibold text-emerald-700">
						{#if data.tasaVenta}
							{formatearTasa(data.tasaVenta.tasa)} COP / Bs
						{:else}
							Sin tasa de ventas
						{/if}
					</span>
				</div>

				{#if data.tasaVenta}
					<p class="mt-3 text-xs text-slate-500">
						Cargada por {data.tasaVenta.registrado_email ?? '—'} ·
						{formatearFechaHora(data.tasaVenta.actualizado_en)}
					</p>
				{/if}

				{#if data.esAdmin}
					<form
						method="POST"
						action="?/guardar_tasa_venta"
						use:enhance={() => {
							guardandoTasaVenta = true;
							return async ({ update }) => {
								guardandoTasaVenta = false;
								await update({ reset: false });
							};
						}}
						class="mt-4 flex flex-wrap items-end gap-3 border-t border-slate-200 pt-4"
					>
						<label class="min-w-[180px] flex-1 text-sm font-medium text-slate-700">
							Tasa de ventas (COP por bolívar)
							<input
								type="text"
								name="tasa_venta"
								inputmode="decimal"
								required
								bind:value={tasaVentaTexto}
								placeholder="Ej: 40"
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
							/>
						</label>
						<button
							type="submit"
							disabled={guardandoTasaVenta || !(tasaVentaIngresada > 0)}
							class="h-[38px] rounded-md bg-slate-900 px-4 py-2 text-sm font-medium text-white hover:bg-slate-700 disabled:cursor-not-allowed disabled:opacity-50"
						>
							{guardandoTasaVenta ? 'Guardando…' : 'Guardar tasa de ventas'}
						</button>
					</form>
					<p class="mt-2 text-xs text-slate-500">
						Si ya había una tasa cargada, se reemplaza para este día. Las ventas ya registradas
						conservan la tasa y el equivalente con el que se hicieron.
					</p>
				{:else}
					<p class="mt-3 text-xs text-slate-500">Solo el administrador puede cambiar la tasa.</p>
				{/if}
			</section>

			<!-- La conversión la hace la caja; el administrador solo carga tasas y consulta. -->
			{#if !data.esAdmin}
				<section class="rounded-lg border border-slate-200 bg-white p-4">
					<h2 class="text-lg font-semibold text-slate-900">Convertir bolívares</h2>
					<p class="text-xs text-slate-500">
						El resultado se actualiza mientras escribís. Al registrar se guarda la tasa vigente y el
						monto queda listo para descontar en el cierre.
					</p>

					{#if !data.tasa}
						<div class="mt-3 rounded-md bg-amber-50 px-4 py-3 text-sm text-amber-900">
							No hay tasa cargada para hoy. Pedile al administrador que la ingrese antes de
							registrar una conversión.
						</div>
					{/if}

					<form
						method="POST"
						action="?/registrar"
						use:enhance={() => {
							guardando = true;
							return async ({ update, result }) => {
								guardando = false;
								await update({ reset: false });
								if (result.type === 'success') montoTexto = '';
							};
						}}
						class="mt-4 space-y-4"
					>
						<label class="block text-sm font-medium text-slate-700">
							Monto en bolívares
							<input
								type="text"
								name="monto_ves"
								inputmode="decimal"
								required
								bind:value={montoTexto}
								placeholder="Ej: 1250,50"
								class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
							/>
						</label>

						<div class="rounded-md bg-emerald-50 p-4">
							<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">
								Resultado automático
							</p>
							<p class="mt-1 text-2xl font-bold text-emerald-900 tabular-nums">
								{formatearMoneda(montoCop)}
							</p>
							<p class="mt-1 text-xs text-emerald-800">
								{formatearBolivares(montoVes)} × {formatearTasa(tasaVigente)} COP por bolívar
							</p>
						</div>

						<button
							type="submit"
							disabled={!puedeRegistrar || guardando}
							class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
						>
							{guardando ? 'Registrando…' : 'Registrar conversión'}
						</button>
						<p class="text-xs text-slate-500">
							Al cerrar la caja se resta {formatearMoneda(montoCop)} del total de ventas, porque ese dinero
							se recibió en bolívares.
						</p>
					</form>
				</section>
			{/if}
		</div>

		<div class="space-y-6">
			<section class="rounded-lg border border-slate-200 bg-white p-4">
				<h2 class="text-lg font-semibold text-slate-900">
					{data.esAdmin ? 'Cambios registrados hoy' : 'Últimos movimientos de hoy'}
				</h2>
				<p class="text-xs text-slate-500">
					{data.conversiones.length}
					{data.conversiones.length === 1 ? 'cambio registrado' : 'cambios registrados'} ·
					{data.fechaHoy} (hora de Venezuela).
				</p>
				<div class="mt-3 grid gap-3 sm:grid-cols-3 lg:grid-cols-1">
					<div class="rounded-md bg-slate-50 p-3">
						<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Bolívares</p>
						<p class="mt-1 text-lg font-bold text-slate-900 tabular-nums">
							{formatearBolivares(totalVes)}
						</p>
					</div>
					<div class="rounded-md bg-emerald-50 p-3">
						<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">Pesos</p>
						<p class="mt-1 text-lg font-bold text-emerald-900 tabular-nums">
							{formatearMoneda(totalCop)}
						</p>
					</div>
					<div class="rounded-md bg-amber-50 p-3">
						<p class="text-xs font-medium tracking-wide text-amber-800 uppercase">
							A descontar en caja
						</p>
						<p class="mt-1 text-lg font-bold text-amber-900 tabular-nums">
							{formatearMoneda(totalCop)}
						</p>
					</div>
				</div>
			</section>

			<section class="rounded-lg border border-slate-200 bg-white">
				<div class="border-b border-slate-200 p-4">
					<h2 class="text-lg font-semibold text-slate-900">Registro de cambios del día</h2>
					<p class="text-xs text-slate-500">
						Los más recientes primero. El administrador ve todos los cambios del local hechos hoy.
					</p>
				</div>

				{#if data.conversiones.length === 0}
					<div class="p-8 text-center text-sm text-slate-500">
						Todavía no hay cambios registrados hoy.
					</div>
				{:else}
					<ul class="divide-y divide-slate-200">
						{#each data.conversiones as movimiento (movimiento.id)}
							<li class="p-4">
								<div class="flex items-start justify-between gap-3">
									<div class="min-w-0">
										<p class="text-sm font-medium text-slate-900">
											{formatearBolivares(movimiento.monto_ves)}
										</p>
										<p class="mt-0.5 text-xs text-slate-500">
											{formatearFechaHora(movimiento.fecha)} · {movimiento.usuario_email ?? '—'}
										</p>
										<p class="mt-0.5 text-xs text-slate-500">
											{formatearTasa(movimiento.tasa)} COP por bolívar
											{#if movimiento.cierre_id}
												· Cierre #{String(movimiento.cierre_id).padStart(6, '0')}
											{:else}
												· Pendiente de cierre
											{/if}
										</p>
									</div>
									<span
										class="shrink-0 text-right text-sm font-semibold text-emerald-800 tabular-nums"
									>
										{formatearMoneda(movimiento.monto_cop)}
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
