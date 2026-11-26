<script lang="ts">
	import { enhance } from '$app/forms';
	import { resolve } from '$app/paths';
	import {
		fechaLocal,
		formatearBolivares,
		formatearFechaHora,
		formatearMoneda,
		formatearTasa,
		ZONA_HORARIA
	} from '#lib/formato.ts';
	import { NEGOCIO } from '#lib/negocio.ts';
	import { etiquetaTipoSalida, gastosEnEfectivo, valorConsumoInterno } from '#lib/salidas.ts';
	import {
		etiquetaMedio,
		etiquetaPresentacion,
		MEDIOS_PAGO,
		type CierreCaja,
		type CierrePeriodo,
		type Venta,
		type VentaItem
	} from '#lib/ventas.ts';
	import type { PageProps } from './$types';

	let { data, form }: PageProps = $props();

	let cerrando = $state(false);

	const total = $derived(data.ventas.reduce((suma, venta) => suma + venta.total, 0));
	const cantidad = $derived(data.ventas.length);
	const ticketPromedio = $derived(cantidad > 0 ? total / cantidad : 0);
	const porMedio = $derived.by(() => {
		const mapa: Record<string, { cantidad: number; total: number }> = {};
		for (const venta of data.ventas) {
			const actual = mapa[venta.medio_pago] ?? { cantidad: 0, total: 0 };
			actual.cantidad += 1;
			actual.total += venta.total;
			mapa[venta.medio_pago] = actual;
		}
		return mapa;
	});

	// Salidas de caja sin cerrar: gastos del local y consumo interno.
	const gastosEfectivo = $derived(gastosEnEfectivo(data.salidasAbiertas));
	const consumoInterno = $derived(valorConsumoInterno(data.salidasAbiertas));

	// Bolívares recibidos: el equivalente en pesos no está en la caja, así que
	// se resta junto con los gastos para que el cierre cuadre.
	const conversionesCop = $derived(
		data.conversionesAbiertas.reduce((suma, movimiento) => suma + movimiento.monto_cop, 0)
	);
	const conversionesVes = $derived(
		data.conversionesAbiertas.reduce((suma, movimiento) => suma + movimiento.monto_ves, 0)
	);
	// Los abonos entran como dinero recibido, igual que una venta.
	const abonosCobrados = $derived(
		data.abonosAbiertos.reduce((suma, abono) => suma + abono.monto, 0)
	);
	const netoCaja = $derived(total + abonosCobrados - gastosEfectivo - conversionesCop);
	const hayMovimientos = $derived(
		cantidad > 0 ||
			data.salidasAbiertas.length > 0 ||
			data.conversionesAbiertas.length > 0 ||
			data.abonosAbiertos.length > 0
	);

	interface GrupoCierres {
		fecha: string;
		cierres: CierreCaja[];
		total: number;
		ventas: number;
	}

	// Cierres agrupados por día (zona horaria de Venezuela).
	const grupos = $derived.by(() => {
		const mapa: Record<string, GrupoCierres> = {};
		for (const registro of data.historial) {
			const clave = fechaLocal(new Date(registro.fecha));
			const grupo = mapa[clave] ?? { fecha: clave, cierres: [], total: 0, ventas: 0 };
			grupo.cierres.push(registro);
			grupo.total += registro.total;
			grupo.ventas += registro.cantidad;
			mapa[clave] = grupo;
		}
		return Object.values(mapa);
	});

	// Cierre recién registrado: lo devuelve la acción del servidor
	const cierre = $derived(
		form && form.exito === true ? (form as { cierre: CierreCaja }).cierre : null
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

	function desglose(cierre: { detalle: CierreCaja['detalle'] }): string {
		if (cierre.detalle.length === 0) return '—';
		return cierre.detalle
			.map((fila) => `${etiquetaMedio(fila.medio_pago)} ${formatearMoneda(fila.total)}`)
			.join(' · ');
	}

	function etiquetaDia(clave: string): string {
		const texto = new Date(`${clave}T12:00:00-04:00`).toLocaleDateString('es-AR', {
			weekday: 'long',
			day: 'numeric',
			month: 'long',
			year: 'numeric',
			timeZone: ZONA_HORARIA
		});
		return texto.charAt(0).toUpperCase() + texto.slice(1);
	}

	function hora(iso: string): string {
		return new Date(iso).toLocaleTimeString('es-AR', {
			timeStyle: 'short',
			timeZone: ZONA_HORARIA
		});
	}

	/** Fecha corta (día/mes/año) en la zona horaria del comercio. */
	function fechaCorta(iso: string): string {
		return new Date(iso).toLocaleDateString('es-AR', {
			day: '2-digit',
			month: '2-digit',
			year: 'numeric',
			timeZone: ZONA_HORARIA
		});
	}

	function etiquetaTipoCierre(tipo: CierrePeriodo['tipo']): string {
		return tipo === 'semanal' ? 'Semanal' : 'Mensual';
	}

	/** Cambia el orden del historial y recarga manteniendo el filtro de fecha. */
	function cambiarOrden(evento: Event) {
		const select = evento.currentTarget as HTMLSelectElement;
		select.form?.requestSubmit();
	}

	function imprimir() {
		window.print();
	}
</script>

<div class="flex flex-wrap items-end justify-between gap-4">
	<div>
		<h1 class="text-2xl font-bold text-slate-900">
			{data.puedeCerrar ? 'Cierre de caja' : 'Cierres de caja'}
		</h1>
		<p class="mt-1 text-sm text-slate-500">
			{data.puedeCerrar
				? 'Ventas registradas desde el último cierre, con el total por medio de pago.'
				: 'Historial de cierres de caja organizado por fecha.'}
		</p>
	</div>
	{#if data.puedeCerrar}
		<a
			href={resolve('/ventas')}
			class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
		>
			Ir a vender
		</a>
	{/if}
</div>

{#if form && !form.exito}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">{form.error}</div>
{/if}

{#if data.error}
	<div class="mt-4 rounded-md bg-red-50 px-4 py-3 text-sm text-red-800">
		<strong class="font-semibold">No se pudo cargar el cierre de caja:</strong>
		{data.error}
	</div>
{:else}
	{#if data.puedeCerrar && form && form.exito && cierre}
		<div class="mt-4 rounded-md bg-green-50 px-4 py-3 text-sm text-green-800">
			<p class="font-medium">{form.mensaje}</p>
			<p class="mt-1">El período quedó cerrado y la caja arranca de cero.</p>
		</div>

		<div class="mt-4 flex flex-wrap gap-2">
			<button
				type="button"
				onclick={imprimir}
				class="rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700"
			>
				Imprimir cierre
			</button>
		</div>

		<div
			id="factura-imprimible"
			class="mt-4 rounded-lg border border-slate-300 bg-white p-6 text-slate-900 shadow-sm"
		>
			<div class="text-center">
				<p class="text-lg font-bold tracking-wide uppercase">{NEGOCIO.nombre}</p>
				<p class="mt-1 text-xs text-slate-600">{NEGOCIO.direccion}</p>
			</div>

			<p class="mt-4 text-center text-sm font-semibold tracking-wide uppercase">
				Cierre de caja N° {String(cierre.id).padStart(6, '0')}
			</p>

			<div
				class="mt-3 space-y-1 border-t border-dashed border-slate-300 pt-3 text-xs text-slate-600"
			>
				<div class="flex justify-between gap-4">
					<span>Fecha</span>
					<span class="font-semibold text-slate-900">{formatearFechaHora(cierre.fecha)}</span>
				</div>
				{#if cierre.usuario_email}
					<div class="flex justify-between gap-4">
						<span>Cerró</span>
						<span class="truncate">{cierre.usuario_email}</span>
					</div>
				{/if}
				<div class="flex justify-between gap-4">
					<span>Ventas</span>
					<span>{cierre.cantidad}</span>
				</div>
			</div>

			<table class="mt-4 w-full text-sm">
				<thead>
					<tr class="border-y border-slate-300 text-xs tracking-wide text-slate-500 uppercase">
						<th class="py-1.5 text-left font-medium">Medio de pago</th>
						<th class="py-1.5 text-right font-medium">Ventas</th>
						<th class="py-1.5 text-right font-medium">Total</th>
					</tr>
				</thead>
				<tbody>
					{#each cierre.detalle as fila (fila.medio_pago)}
						<tr class="border-b border-slate-100">
							<td class="py-1.5">{etiquetaMedio(fila.medio_pago)}</td>
							<td class="py-1.5 text-right tabular-nums">{fila.cantidad}</td>
							<td class="py-1.5 text-right whitespace-nowrap tabular-nums">
								{formatearMoneda(fila.total)}
							</td>
						</tr>
					{/each}
				</tbody>
			</table>

			<div class="mt-4 space-y-1 border-t-2 border-slate-800 pt-3">
				<div class="flex items-baseline justify-between gap-4">
					<span class="text-sm font-semibold tracking-wide uppercase">Total ventas</span>
					<span class="text-lg font-bold tabular-nums">{formatearMoneda(cierre.total)}</span>
				</div>
				{#if (cierre.abonos ?? 0) > 0}
					<div class="flex items-baseline justify-between gap-4 text-sm text-slate-600">
						<span>Abonos de clientes</span>
						<span class="tabular-nums">+{formatearMoneda(cierre.abonos ?? 0)}</span>
					</div>
				{/if}
				{#if (cierre.gastos ?? 0) > 0}
					<div class="flex items-baseline justify-between gap-4 text-sm text-slate-600">
						<span>Gastos en efectivo</span>
						<span class="tabular-nums">-{formatearMoneda(cierre.gastos ?? 0)}</span>
					</div>
				{/if}
				{#if (cierre.conversiones ?? 0) > 0}
					<div class="flex items-baseline justify-between gap-4 text-sm text-slate-600">
						<span>Cambio de bolívares a pesos</span>
						<span class="tabular-nums">-{formatearMoneda(cierre.conversiones ?? 0)}</span>
					</div>
				{/if}
				<div class="flex items-baseline justify-between gap-4">
					<span class="text-sm font-semibold tracking-wide uppercase">Neto en caja</span>
					<span class="text-2xl font-bold tabular-nums">
						{formatearMoneda(cierre.neto ?? cierre.total)}
					</span>
				</div>
			</div>

			<p class="mt-6 text-center text-[10px] text-slate-400">
				Comprobante interno de cierre · Gracias por su trabajo
			</p>
		</div>
	{/if}

	{#if data.puedeCerrar}
		<section class="mt-6 rounded-lg border border-slate-200 bg-white p-5">
			<div class="flex flex-wrap items-baseline justify-between gap-2">
				<h2 class="text-lg font-semibold text-slate-900">Caja abierta</h2>
				<span class="text-sm text-slate-500">
					{cantidad}
					{cantidad === 1 ? 'venta' : 'ventas'} · {data.salidasAbiertas.length}
					{data.salidasAbiertas.length === 1 ? 'salida' : 'salidas'} ·
					{data.conversionesAbiertas.length}
					{data.conversionesAbiertas.length === 1 ? 'cambio' : 'cambios'} ·
					{data.abonosAbiertos.length}
					{data.abonosAbiertos.length === 1 ? 'abono' : 'abonos'} sin cerrar
				</span>
			</div>

			<div class="mt-4 grid gap-4 sm:grid-cols-3">
				<div class="rounded-md bg-slate-50 p-4">
					<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Total ventas</p>
					<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
						{formatearMoneda(total)}
					</p>
				</div>
				<div class="rounded-md bg-slate-50 p-4">
					<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Ventas</p>
					<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">{cantidad}</p>
				</div>
				<div class="rounded-md bg-slate-50 p-4">
					<p class="text-xs font-medium tracking-wide text-slate-500 uppercase">Ticket promedio</p>
					<p class="mt-1 text-2xl font-bold text-slate-900 tabular-nums">
						{formatearMoneda(ticketPromedio)}
					</p>
				</div>
			</div>

			<div class="mt-4 grid gap-3 sm:grid-cols-3">
				{#each MEDIOS_PAGO as medio (medio.valor)}
					{@const acumulado = porMedio[medio.valor] ?? { cantidad: 0, total: 0 }}
					<div class="rounded-md border border-slate-200 px-3 py-2">
						<p class="text-xs text-slate-500">{medio.etiqueta}</p>
						<p class="font-semibold text-slate-900 tabular-nums">
							{formatearMoneda(acumulado.total)}
						</p>
						<p class="text-xs text-slate-400">
							{acumulado.cantidad}
							{acumulado.cantidad === 1 ? 'venta' : 'ventas'}
						</p>
					</div>
				{/each}
			</div>

			<div class="mt-4 rounded-md border border-slate-200 p-4">
				<div class="flex flex-wrap items-center justify-between gap-2">
					<div>
						<p class="text-sm font-semibold text-slate-900">Salidas de caja</p>
						<p class="text-xs text-slate-500">
							Gastos del local y consumo interno registrados desde el último cierre.
						</p>
					</div>
					<a
						href={resolve('/salidas')}
						class="rounded-md border border-amber-300 px-3 py-1.5 text-sm font-medium text-amber-800 hover:bg-amber-50"
					>
						Registrar salida
					</a>
				</div>

				<div class="mt-3 grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
					<div class="rounded-md bg-amber-50 p-3">
						<p class="text-xs font-medium tracking-wide text-amber-800 uppercase">
							Gastos en efectivo
						</p>
						<p class="mt-1 text-xl font-bold text-amber-900 tabular-nums">
							{formatearMoneda(gastosEfectivo)}
						</p>
						<p class="text-[10px] text-amber-700">Se resta del total al cerrar</p>
					</div>
					<div class="rounded-md bg-emerald-50 p-3">
						<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">
							Consumo interno
						</p>
						<p class="mt-1 text-xl font-bold text-emerald-900 tabular-nums">
							{formatearMoneda(consumoInterno)}
						</p>
						<p class="text-[10px] text-emerald-700">Valor de referencia, no afecta la caja</p>
					</div>
					<div class="rounded-md bg-emerald-50 p-3">
						<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">
							Abonos cobrados
						</p>
						<p class="mt-1 text-xl font-bold text-emerald-900 tabular-nums">
							+{formatearMoneda(abonosCobrados)}
						</p>
						<p class="text-[10px] text-emerald-700">Se suman al cierre</p>
					</div>
					<div class="rounded-md bg-blue-50 p-3">
						<p class="text-xs font-medium tracking-wide text-blue-800 uppercase">Neto en caja</p>
						<p class="mt-1 text-xl font-bold text-blue-900 tabular-nums">
							{formatearMoneda(netoCaja)}
						</p>
						<p class="text-[10px] text-blue-700">Ventas + abonos - gastos - cambios</p>
					</div>
				</div>

				{#if data.salidasAbiertas.length > 0}
					<ul class="mt-3 divide-y divide-slate-200 border-t border-slate-200">
						{#each data.salidasAbiertas as salida (salida.id)}
							<li class="flex items-start justify-between gap-3 py-2">
								<div class="min-w-0">
									<span
										class="inline-block rounded-full px-2 py-0.5 text-[10px] font-semibold {salida.tipo ===
										'gasto'
											? 'bg-amber-100 text-amber-800'
											: 'bg-emerald-100 text-emerald-800'}"
									>
										{etiquetaTipoSalida(salida.tipo)}
									</span>
									<p class="mt-1 text-sm text-slate-700">{salida.nota}</p>
									<p class="text-xs text-slate-500">
										{formatearFechaHora(salida.fecha)}
										{#if salida.tipo === 'consumo'}
											· {salida.cantidad}
											{etiquetaPresentacion(salida.presentacion ?? 'unidad', salida.cantidad ?? 1)} de
											{salida.nombre_producto ?? 'producto eliminado'}
										{:else}
											· {etiquetaMedio(salida.medio_pago ?? 'efectivo')}
										{/if}
									</p>
								</div>
								<span
									class="shrink-0 text-sm font-semibold tabular-nums {salida.tipo === 'gasto'
										? 'text-amber-800'
										: 'text-emerald-800'}"
								>
									{formatearMoneda(salida.monto)}
								</span>
							</li>
						{/each}
					</ul>
				{/if}
			</div>

			<div class="mt-4 rounded-md border border-blue-200 p-4">
				<div class="flex flex-wrap items-center justify-between gap-2">
					<div>
						<p class="text-sm font-semibold text-slate-900">Cambio de moneda pendiente</p>
						<p class="text-xs text-slate-500">
							Bolívares recibidos en lugar de pesos. El equivalente se descuenta al cerrar.
						</p>
					</div>
					<a
						href={resolve('/cambio-moneda')}
						class="rounded-md border border-blue-300 px-3 py-1.5 text-sm font-medium text-blue-800 hover:bg-blue-50"
					>
						Registrar cambio
					</a>
				</div>

				<div class="mt-3 grid gap-3 sm:grid-cols-2">
					<div class="rounded-md bg-blue-50 p-3">
						<p class="text-xs font-medium tracking-wide text-blue-800 uppercase">Bolívares</p>
						<p class="mt-1 text-xl font-bold text-blue-900 tabular-nums">
							{formatearBolivares(conversionesVes)}
						</p>
					</div>
					<div class="rounded-md bg-amber-50 p-3">
						<p class="text-xs font-medium tracking-wide text-amber-800 uppercase">
							Equivalente a descontar
						</p>
						<p class="mt-1 text-xl font-bold text-amber-900 tabular-nums">
							-{formatearMoneda(conversionesCop)}
						</p>
					</div>
				</div>

				{#if data.conversionesAbiertas.length > 0}
					<ul class="mt-3 divide-y divide-slate-200 border-t border-slate-200">
						{#each data.conversionesAbiertas as movimiento (movimiento.id)}
							<li class="flex items-start justify-between gap-3 py-2">
								<div class="min-w-0">
									<p class="text-sm text-slate-700">
										{formatearBolivares(movimiento.monto_ves)} a
										{formatearTasa(movimiento.tasa)} COP por bolívar
									</p>
									<p class="text-xs text-slate-500">
										{formatearFechaHora(movimiento.fecha)} ·
										{movimiento.usuario_email ?? '—'}
									</p>
								</div>
								<span class="shrink-0 text-sm font-semibold text-amber-800 tabular-nums">
									-{formatearMoneda(movimiento.monto_cop)}
								</span>
							</li>
						{/each}
					</ul>
				{/if}
			</div>

			<div class="mt-4 rounded-md border border-emerald-200 p-4">
				<div class="flex flex-wrap items-center justify-between gap-2">
					<div>
						<p class="text-sm font-semibold text-slate-900">Abonos pendientes</p>
						<p class="text-xs text-slate-500">
							Deudas cobradas que se suman como ingreso al cerrar la caja.
						</p>
					</div>
					<a
						href={resolve('/cuentas-por-cobrar')}
						class="rounded-md border border-emerald-300 px-3 py-1.5 text-sm font-medium text-emerald-800 hover:bg-emerald-50"
					>
						Ver cuentas por cobrar
					</a>
				</div>

				<div class="mt-3 rounded-md bg-emerald-50 p-3">
					<p class="text-xs font-medium tracking-wide text-emerald-800 uppercase">Total a sumar</p>
					<p class="mt-1 text-xl font-bold text-emerald-900 tabular-nums">
						+{formatearMoneda(abonosCobrados)}
					</p>
				</div>

				{#if data.abonosAbiertos.length > 0}
					<ul class="mt-3 divide-y divide-slate-200 border-t border-slate-200">
						{#each data.abonosAbiertos as abono (abono.id)}
							<li class="flex items-start justify-between gap-3 py-2">
								<div class="min-w-0">
									<p class="text-sm text-slate-700">
										Abono con {etiquetaMedio(abono.medio_pago)}
										{#if abono.nota}
											· {abono.nota}{/if}
									</p>
									<p class="text-xs text-slate-500">
										{formatearFechaHora(abono.fecha)} ·
										{abono.usuario_email ?? '—'}
									</p>
								</div>
								<span class="shrink-0 text-sm font-semibold text-emerald-800 tabular-nums">
									+{formatearMoneda(abono.monto)}
								</span>
							</li>
						{/each}
					</ul>
				{/if}
			</div>

			<form
				method="POST"
				action="?/cerrar"
				use:enhance={() => {
					cerrando = true;
					return async ({ update }) => {
						cerrando = false;
						// reset: false conserva el cierre devuelto para mostrar el ticket.
						await update({ reset: false });
					};
				}}
				onsubmit={(event) => {
					if (
						!confirm(
							`¿Cerrar la caja con ${cantidad} ${cantidad === 1 ? 'venta' : 'ventas'} por ${formatearMoneda(total)}${
								abonosCobrados > 0 ? ` y ${formatearMoneda(abonosCobrados)} en abonos` : ''
							}${
								gastosEfectivo > 0
									? ` y ${formatearMoneda(gastosEfectivo)} en gastos en efectivo`
									: ''
							}${
								conversionesCop > 0
									? ` y ${formatearMoneda(conversionesCop)} en cambio de bolívares a pesos`
									: ''
							}? El neto en caja es ${formatearMoneda(netoCaja)}. Después el período arranca de cero.`
						)
					) {
						event.preventDefault();
					}
				}}
				class="mt-5"
			>
				<button
					type="submit"
					disabled={!hayMovimientos || cerrando}
					class="w-full rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
				>
					{cerrando ? 'Cerrando…' : 'Cerrar caja'}
				</button>
				<p class="mt-2 text-xs text-slate-500">
					El sistema suma las ventas y los abonos, resta los gastos en efectivo y el cambio de
					bolívares a pesos, guarda el cierre y deja la caja en cero automáticamente.
				</p>
			</form>
		</section>

		<section class="mt-8">
			<h2 class="text-lg font-semibold text-slate-900">Movimientos de la caja</h2>
			<p class="text-sm text-slate-500">Ventas facturadas desde el último cierre.</p>

			{#if cantidad === 0}
				<div
					class="mt-4 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
				>
					<p class="font-medium text-slate-700">
						{hayMovimientos ? 'No hay ventas sin cerrar' : 'No hay movimientos para cerrar'}
					</p>
					<p class="mt-1 text-sm">
						{hayMovimientos
							? 'Solo hay salidas o cambios de moneda pendientes; podés cerrar la caja igual.'
							: 'Las ventas nuevas van a aparecer acá.'}
					</p>
				</div>
			{:else}
				<div class="mt-4 overflow-x-auto rounded-lg border border-slate-200 bg-white">
					<table class="w-full text-left text-sm">
						<thead
							class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
						>
							<tr>
								<th class="px-4 py-3">Fecha y hora</th>
								<th class="px-4 py-3">Cajero</th>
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
			{/if}
		</section>
	{/if}

	<section class="mt-8">
		<h2 class="text-lg font-semibold text-slate-900">
			{data.puedeCerrar ? 'Cierres anteriores' : 'Historial de cierres'}
		</h2>
		<p class="text-sm text-slate-500">
			{#if data.fecha}
				Mostrando los cierres del día seleccionado.
			{:else if data.orden === 'antiguo'}
				Cierres agrupados por fecha, del más antiguo al más reciente.
			{:else}
				Cierres agrupados por fecha, del más reciente al más antiguo.
			{/if}
		</p>

		{#if !data.puedeCerrar}
			<form
				method="GET"
				action={resolve('/cierre-caja')}
				class="mt-4 flex flex-wrap items-end gap-3"
			>
				<label class="block text-sm font-medium text-slate-700">
					Buscar cierres por fecha
					<input
						type="date"
						name="fecha"
						value={data.fecha}
						class="mt-1 rounded-md border border-slate-300 bg-white px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					/>
				</label>
				<label class="block text-sm font-medium text-slate-700">
					Ordenar por fecha
					<select
						name="orden"
						value={data.orden}
						onchange={cambiarOrden}
						class="mt-1 block rounded-md border border-slate-300 bg-white px-3 py-2 text-sm focus:border-blue-500 focus:outline-none"
					>
						<option value="reciente">Más recientes primero</option>
						<option value="antiguo">Más antiguos primero</option>
					</select>
				</label>
				<button
					type="submit"
					class="rounded-md bg-blue-600 px-4 py-2 text-sm font-medium text-white hover:bg-blue-700"
				>
					Buscar
				</button>
				{#if data.fecha}
					<a
						href="{resolve('/cierre-caja')}?orden={data.orden}"
						class="rounded-md border border-slate-300 px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
					>
						Ver todos
					</a>
				{/if}
			</form>
		{/if}

		{#if grupos.length === 0}
			<div
				class="mt-4 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
			>
				<p class="font-medium text-slate-700">
					{data.fecha ? 'No hay cierres para esa fecha' : 'Todavía no hay cierres'}
				</p>
				<p class="mt-1 text-sm">
					{#if data.fecha}
						Probá con otra fecha o mirá el historial completo.
					{:else if data.puedeCerrar}
						El primero va a aparecer cuando uses «Cerrar caja».
					{:else}
						Los cierres que haga el cajero van a aparecer acá.
					{/if}
				</p>
			</div>
		{:else}
			<div class="mt-4 space-y-6">
				{#each grupos as grupo (grupo.fecha)}
					<div>
						<div class="flex flex-wrap items-baseline justify-between gap-2">
							<h3 class="text-sm font-semibold text-slate-900">{etiquetaDia(grupo.fecha)}</h3>
							<p class="text-xs text-slate-500">
								{grupo.cierres.length}
								{grupo.cierres.length === 1 ? 'cierre' : 'cierres'} ·
								{grupo.ventas}
								{grupo.ventas === 1 ? 'venta' : 'ventas'} ·
								<span class="font-semibold text-slate-900">{formatearMoneda(grupo.total)}</span>
							</p>
						</div>

						<div class="mt-2 overflow-x-auto rounded-lg border border-slate-200 bg-white">
							<table class="w-full text-left text-sm">
								<thead
									class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
								>
									<tr>
										<th class="px-4 py-3">Cierre</th>
										<th class="px-4 py-3">Cerró</th>
										<th class="px-4 py-3">Ventas</th>
										<th class="px-4 py-3">Desglose</th>
										<th class="px-4 py-3 text-right">Total ventas</th>
										<th class="px-4 py-3 text-right">Abonos</th>
										<th class="px-4 py-3 text-right">Gastos</th>
										<th class="px-4 py-3 text-right">Cambios</th>
										<th class="px-4 py-3 text-right">Neto</th>
									</tr>
								</thead>
								<tbody class="divide-y divide-slate-200">
									{#each grupo.cierres as registro (registro.id)}
										<tr class="hover:bg-slate-50">
											<td class="px-4 py-3 whitespace-nowrap text-slate-600">
												{hora(registro.fecha)}
												<span class="block text-xs text-slate-400">
													#{String(registro.id).padStart(6, '0')}
												</span>
											</td>
											<td class="px-4 py-3 text-slate-600">{registro.usuario_email ?? '—'}</td>
											<td class="px-4 py-3 text-slate-600 tabular-nums">{registro.cantidad}</td>
											<td class="max-w-xs truncate px-4 py-3 text-slate-600">
												{desglose(registro)}
											</td>
											<td class="px-4 py-3 text-right text-slate-600 tabular-nums">
												{formatearMoneda(registro.total)}
											</td>
											<td class="px-4 py-3 text-right text-emerald-800 tabular-nums">
												{(registro.abonos ?? 0) > 0
													? `+${formatearMoneda(registro.abonos ?? 0)}`
													: '—'}
											</td>
											<td class="px-4 py-3 text-right text-amber-700 tabular-nums">
												{(registro.gastos ?? 0) > 0
													? `-${formatearMoneda(registro.gastos ?? 0)}`
													: '—'}
											</td>
											<td class="px-4 py-3 text-right text-amber-700 tabular-nums">
												{(registro.conversiones ?? 0) > 0
													? `-${formatearMoneda(registro.conversiones ?? 0)}`
													: '—'}
											</td>
											<td class="px-4 py-3 text-right font-semibold text-slate-900 tabular-nums">
												{formatearMoneda(registro.neto ?? registro.total)}
											</td>
										</tr>
									{/each}
								</tbody>
							</table>
						</div>
					</div>
				{/each}
			</div>
		{/if}
	</section>

	{#if !data.puedeCerrar}
		<section class="mt-8">
			<div class="flex flex-wrap items-baseline justify-between gap-2">
				<div>
					<h2 class="text-lg font-semibold text-slate-900">Cambios de moneda pendientes</h2>
					<p class="text-sm text-slate-500">
						Bolívares registrados que todavía no se descontaron en un cierre.
					</p>
				</div>
				<a
					href={resolve('/cambio-moneda')}
					class="rounded-md border border-amber-300 px-4 py-2 text-sm font-medium text-amber-800 hover:bg-amber-50"
				>
					Ver todos los cambios
				</a>
			</div>

			{#if data.conversionesAbiertas.length === 0}
				<div
					class="mt-4 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
				>
					<p class="font-medium text-slate-700">No hay cambios pendientes</p>
					<p class="mt-1 text-sm">Todos los movimientos ya quedaron incluidos en un cierre.</p>
				</div>
			{:else}
				<div class="mt-4 overflow-x-auto rounded-lg border border-slate-200 bg-white">
					<table class="w-full text-left text-sm">
						<thead
							class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
						>
							<tr>
								<th class="px-4 py-3">Fecha</th>
								<th class="px-4 py-3">Registró</th>
								<th class="px-4 py-3 text-right">Bolívares</th>
								<th class="px-4 py-3 text-right">Equivalente a descontar</th>
							</tr>
						</thead>
						<tbody class="divide-y divide-slate-200">
							{#each data.conversionesAbiertas as movimiento (movimiento.id)}
								<tr class="hover:bg-slate-50">
									<td class="px-4 py-3 whitespace-nowrap text-slate-600">
										{formatearFechaHora(movimiento.fecha)}
									</td>
									<td class="px-4 py-3 text-slate-600">
										{movimiento.usuario_email ?? '—'}
									</td>
									<td class="px-4 py-3 text-right text-slate-600 tabular-nums">
										{formatearBolivares(movimiento.monto_ves)}
									</td>
									<td class="px-4 py-3 text-right font-semibold text-amber-800 tabular-nums">
										-{formatearMoneda(movimiento.monto_cop)}
									</td>
								</tr>
							{/each}
						</tbody>
					</table>
				</div>
			{/if}
		</section>

		<section class="mt-8">
			<div class="flex flex-wrap items-baseline justify-between gap-2">
				<div>
					<h2 class="text-lg font-semibold text-slate-900">Salidas de caja</h2>
					<p class="text-sm text-slate-500">
						Gastos del local y consumos internos con el comentario que dejó la caja, del más
						reciente al más antiguo.
					</p>
				</div>
				<a
					href={resolve('/salidas')}
					class="rounded-md border border-amber-300 px-4 py-2 text-sm font-medium text-amber-800 hover:bg-amber-50"
				>
					Ver todas
				</a>
			</div>

			{#if data.salidasHistorial.length === 0}
				<div
					class="mt-4 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
				>
					<p class="font-medium text-slate-700">Todavía no hay salidas de caja</p>
					<p class="mt-1 text-sm">Los gastos y consumos que registre la caja van a aparecer acá.</p>
				</div>
			{:else}
				<div class="mt-4 overflow-x-auto rounded-lg border border-slate-200 bg-white">
					<table class="w-full text-left text-sm">
						<thead
							class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
						>
							<tr>
								<th class="px-4 py-3">Fecha y hora</th>
								<th class="px-4 py-3">Tipo</th>
								<th class="px-4 py-3">Detalle</th>
								<th class="px-4 py-3">Comentario</th>
								<th class="px-4 py-3">Registró</th>
								<th class="px-4 py-3 text-right">Monto</th>
								<th class="px-4 py-3">Cierre</th>
							</tr>
						</thead>
						<tbody class="divide-y divide-slate-200">
							{#each data.salidasHistorial as salida (salida.id)}
								<tr class="hover:bg-slate-50">
									<td class="px-4 py-3 whitespace-nowrap text-slate-600">
										{formatearFechaHora(salida.fecha)}
									</td>
									<td class="px-4 py-3">
										<span
											class="inline-block rounded-full px-2 py-0.5 text-[10px] font-semibold {salida.tipo ===
											'gasto'
												? 'bg-amber-100 text-amber-800'
												: 'bg-emerald-100 text-emerald-800'}"
										>
											{etiquetaTipoSalida(salida.tipo)}
										</span>
									</td>
									<td class="max-w-xs px-4 py-3 text-slate-600">
										{#if salida.tipo === 'gasto'}
											{etiquetaMedio(salida.medio_pago ?? 'efectivo')}
										{:else}
											{salida.cantidad}
											{etiquetaPresentacion(salida.presentacion ?? 'unidad', salida.cantidad ?? 1)} de
											{salida.nombre_producto ?? 'producto eliminado'}
											({salida.unidades} unidades)
										{/if}
									</td>
									<td class="max-w-xs px-4 py-3 text-slate-700">{salida.nota}</td>
									<td class="px-4 py-3 text-slate-600">{salida.usuario_email ?? '—'}</td>
									<td
										class="px-4 py-3 text-right font-semibold whitespace-nowrap tabular-nums {salida.tipo ===
										'gasto'
											? 'text-amber-800'
											: 'text-emerald-800'}"
									>
										{formatearMoneda(salida.monto)}
										{#if salida.tipo === 'consumo'}
											<span class="block text-[10px] font-normal text-slate-500"> Valor ref. </span>
										{/if}
									</td>
									<td class="px-4 py-3 whitespace-nowrap text-slate-600">
										{#if salida.cierre_id}
											#{String(salida.cierre_id).padStart(6, '0')}
										{:else}
											<span class="text-blue-700">Abierta</span>
										{/if}
									</td>
								</tr>
							{/each}
						</tbody>
					</table>
				</div>
			{/if}
		</section>
	{/if}

	{#if !data.puedeCerrar}
		<section class="mt-8">
			<h2 class="text-lg font-semibold text-slate-900">Cierres automáticos</h2>
			<p class="text-sm text-slate-500">
				El cierre semanal se genera solo los sábados a las 18:00 y el mensual el último día del mes
				a las 23:59 (hora de Venezuela), a partir de los cierres diarios.
			</p>

			{#if data.periodos.length === 0}
				<div
					class="mt-4 rounded-lg border border-dashed border-slate-300 bg-white p-8 text-center text-slate-500"
				>
					<p class="font-medium text-slate-700">Todavía no hay cierres automáticos</p>
					<p class="mt-1 text-sm">
						Van a aparecer acá después del primer sábado o del último día del mes.
					</p>
				</div>
			{:else}
				<div class="mt-4 overflow-x-auto rounded-lg border border-slate-200 bg-white">
					<table class="w-full text-left text-sm">
						<thead
							class="border-b border-slate-200 bg-slate-50 text-xs tracking-wide text-slate-500 uppercase"
						>
							<tr>
								<th class="px-4 py-3">Tipo</th>
								<th class="px-4 py-3">Período</th>
								<th class="px-4 py-3">Cierres</th>
								<th class="px-4 py-3">Ventas</th>
								<th class="px-4 py-3">Desglose</th>
								<th class="px-4 py-3 text-right">Total ventas</th>
								<th class="px-4 py-3 text-right">Abonos</th>
								<th class="px-4 py-3 text-right">Gastos</th>
								<th class="px-4 py-3 text-right">Cambios</th>
								<th class="px-4 py-3 text-right">Neto</th>
							</tr>
						</thead>
						<tbody class="divide-y divide-slate-200">
							{#each data.periodos as periodo (periodo.id)}
								<tr class="hover:bg-slate-50">
									<td class="px-4 py-3">
										<span
											class="rounded-full bg-blue-50 px-2 py-0.5 text-xs font-semibold text-blue-700"
										>
											{etiquetaTipoCierre(periodo.tipo)}
										</span>
									</td>
									<td class="px-4 py-3 whitespace-nowrap text-slate-600">
										{fechaCorta(periodo.desde)} — {fechaCorta(periodo.hasta)}
									</td>
									<td class="px-4 py-3 text-slate-600 tabular-nums">{periodo.cierres}</td>
									<td class="px-4 py-3 text-slate-600 tabular-nums">{periodo.ventas}</td>
									<td class="max-w-xs truncate px-4 py-3 text-slate-600">
										{desglose(periodo)}
									</td>
									<td class="px-4 py-3 text-right text-slate-600 tabular-nums">
										{formatearMoneda(periodo.total)}
									</td>
									<td class="px-4 py-3 text-right text-emerald-800 tabular-nums">
										{(periodo.abonos ?? 0) > 0 ? `+${formatearMoneda(periodo.abonos ?? 0)}` : '—'}
									</td>
									<td class="px-4 py-3 text-right text-amber-700 tabular-nums">
										{(periodo.gastos ?? 0) > 0 ? `-${formatearMoneda(periodo.gastos ?? 0)}` : '—'}
									</td>
									<td class="px-4 py-3 text-right text-amber-700 tabular-nums">
										{(periodo.conversiones ?? 0) > 0
											? `-${formatearMoneda(periodo.conversiones ?? 0)}`
											: '—'}
									</td>
									<td class="px-4 py-3 text-right font-semibold text-slate-900 tabular-nums">
										{formatearMoneda(periodo.neto ?? periodo.total)}
									</td>
								</tr>
							{/each}
						</tbody>
					</table>
				</div>
			{/if}
		</section>
	{/if}
{/if}
