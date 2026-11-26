<script lang="ts">
	import { resolve } from '$app/paths';
	import {
		formatearBolivares,
		formatearFecha,
		formatearFechaHora,
		formatearMoneda,
		formatearTasa
	} from '#lib/formato.ts';
	import {
		etiquetaMedio,
		etiquetaPresentacion,
		MEDIOS_PAGO,
		type Venta,
		type VentaItem
	} from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	let { data }: PageProps = $props();

	const OPCIONES = [
		{ valor: 'dia', etiqueta: 'Hoy' },
		{ valor: 'semana', etiqueta: 'Semana' },
		{ valor: 'mes', etiqueta: 'Mes' }
	] as const;

	const ticketPromedioHoy = $derived(
		data.resumenHoy.cantidad > 0 ? data.resumenHoy.total / data.resumenHoy.cantidad : 0
	);
	const ticketPromedio = $derived(
		data.resumenPeriodo.cantidad > 0 ? data.resumenPeriodo.total / data.resumenPeriodo.cantidad : 0
	);

	function detalleItem(item: VentaItem): string {
		const presentacion = item.presentacion ?? 'unidad';
		if (presentacion === 'unidad') return `${item.cantidad}× ${item.nombre}`;
		return `${item.cantidad} ${etiquetaPresentacion(presentacion, item.cantidad)} × ${item.nombre}`;
	}

	function detalle(venta: Venta): string {
		if (venta.items.length === 0) return '—';
		return venta.items.map(detalleItem).join(', ');
	}
</script>

<div class="flex flex-wrap items-end justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">Reportes</h1>
		<p class="mt-1 text-sm text-slate-500">Cortes de caja e historial de ventas.</p>
	</div>
	<p class="text-sm text-slate-500">{formatearFecha(data.fechaCorte)}</p>
</div>

{#if data.error}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
		<strong class="font-semibold">No se pudieron cargar los reportes:</strong>
		{data.error}
	</div>
{:else}
	<section class="mt-6 rounded-lg border border-slate-200 bg-white p-5">
		<div class="flex flex-wrap items-baseline justify-between gap-2">
			<h2 class="text-lg font-semibold text-slate-900">Corte de caja de hoy</h2>
			{#if data.resumenHoy.cantidad === 0}
				<span class="text-sm text-slate-500">Todavía no hay ventas registradas hoy.</span>
			{/if}
		</div>

		<div class="mt-4 grid gap-4 sm:grid-cols-3">
			<div class="rounded-md bg-slate-50 p-4">
				<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Total vendido</p>
				<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
					{formatearMoneda(data.resumenHoy.total)}
				</p>
			</div>
			<div class="rounded-md bg-slate-50 p-4">
				<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Ventas</p>
				<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
					{data.resumenHoy.cantidad}
				</p>
			</div>
			<div class="rounded-md bg-slate-50 p-4">
				<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Ticket promedio</p>
				<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
					{formatearMoneda(ticketPromedioHoy)}
				</p>
			</div>
		</div>

		<div class="mt-4 grid gap-3 sm:grid-cols-3">
			{#each MEDIOS_PAGO as medio (medio.valor)}
				<div class="rounded-md border border-slate-200 px-3 py-2">
					<p class="text-xs text-slate-500">{medio.etiqueta}</p>
					<p class="font-semibold text-slate-900 tabular-nums">
						{formatearMoneda(data.resumenHoy.porMedio[medio.valor] ?? 0)}
					</p>
				</div>
			{/each}
		</div>
	</section>

	<section class="mt-8">
		<div class="flex flex-wrap items-center justify-between gap-3">
			<div>
				<h2 class="text-lg font-semibold text-slate-900">Historial</h2>
				<p class="text-sm text-slate-500">{data.etiquetaPeriodo}</p>
			</div>
			<form
				method="GET"
				action={resolve('/reportes')}
				class="flex gap-1 rounded-lg border border-slate-200 bg-white p-1"
			>
				{#each OPCIONES as opcion (opcion.valor)}
					<button
						type="submit"
						name="periodo"
						value={opcion.valor}
						aria-current={data.periodo === opcion.valor ? 'page' : undefined}
						class="rounded-md px-3 py-1.5 text-sm {data.periodo === opcion.valor
							? 'bg-blue-600 font-medium text-white'
							: 'text-slate-600 hover:bg-slate-100'}"
					>
						{opcion.etiqueta}
					</button>
				{/each}
			</form>
		</div>

		<div class="mt-4 grid gap-4 sm:grid-cols-3">
			<div class="rounded-lg border border-slate-200 bg-white p-4">
				<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Total del período</p>
				<p class="mt-1 text-xl font-bold text-slate-900 tabular-nums">
					{formatearMoneda(data.resumenPeriodo.total)}
				</p>
			</div>
			<div class="rounded-lg border border-slate-200 bg-white p-4">
				<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Ventas</p>
				<p class="mt-1 text-xl font-bold text-slate-900 tabular-nums">
					{data.resumenPeriodo.cantidad}
				</p>
			</div>
			<div class="rounded-lg border border-slate-200 bg-white p-4">
				<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Ticket promedio</p>
				<p class="mt-1 text-xl font-bold text-slate-900 tabular-nums">
					{formatearMoneda(ticketPromedio)}
				</p>
			</div>
		</div>

		{#if data.ventas.length === 0}
			<div
				class="mt-4 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
			>
				<p class="font-medium text-slate-700">No hay ventas en este período</p>
				<p class="mt-1 text-sm">Las ventas que se registren van a aparecer acá.</p>
			</div>
		{:else}
			<div class="mt-4 overflow-x-auto rounded-lg border border-slate-200 bg-white">
				<table class="w-full text-left text-sm">
					<thead
						class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
					>
						<tr>
							<th class="px-4 py-3">Fecha y hora</th>
							<th class="px-4 py-3">Usuario</th>
							<th class="px-4 py-3">Medio</th>
							<th class="px-4 py-3">Detalle</th>
							<th class="px-4 py-3 text-right">Total (COP)</th>
							<th class="px-4 py-3 text-right">Total (Bs)</th>
						</tr>
					</thead>
					<tbody class="divide-y divide-slate-200">
						{#each data.ventas as venta (venta.id)}
							<tr class="hover:bg-slate-50">
								<td class="px-4 py-3 whitespace-nowrap text-slate-600">
									{formatearFechaHora(venta.fecha)}
									<span class="block text-xs text-slate-400">#{venta.id}</span>
								</td>
								<td class="px-4 py-3 text-slate-600">{venta.usuario_email ?? '—'}</td>
								<td class="px-4 py-3 text-slate-600">{etiquetaMedio(venta.medio_pago)}</td>
								<td class="max-w-xs truncate px-4 py-3 text-slate-600" title={detalle(venta)}>
									{detalle(venta)}
								</td>
								<td class="px-4 py-3 text-right font-semibold text-slate-900 tabular-nums">
									{formatearMoneda(venta.total)}
								</td>
								<td class="px-4 py-3 text-right font-semibold text-emerald-800 tabular-nums">
									{#if venta.total_ves !== null}
										{formatearBolivares(venta.total_ves)}
										<span class="block text-[10px] font-normal text-slate-400">
											tasa {formatearTasa(venta.tasa_venta ?? 0)}
										</span>
									{:else}
										<span class="font-normal text-slate-400">—</span>
									{/if}
								</td>
							</tr>
						{/each}
					</tbody>
				</table>
			</div>
			{#if data.ventas.length === 200}
				<p class="mt-2 text-xs text-slate-500">
					Se muestran las últimas 200 ventas del período. Los totales de arriba incluyen todas.
				</p>
			{/if}
		{/if}
	</section>
{/if}
