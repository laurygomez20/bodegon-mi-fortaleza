<script lang="ts">
	import { resolve } from '$app/paths';
	import fondoInicio from '#lib/assets/fondo-app.jpeg';
	import type { PageProps } from './$types';

	let { data }: PageProps = $props();
</script>

<div
	class="inicio-hero rounded-lg border border-white/60 bg-white p-8 shadow-xl shadow-slate-900/25"
	style={`--fondo-inicio: url("${fondoInicio}")`}
>
	<h1 class="text-2xl font-bold text-slate-900">Bodegón Mi Fortaleza</h1>
	<p class="mt-2 text-slate-600">
		{data.rol === 'administrador'
			? 'Administración de inventario, usuarios, reportes y cierres.'
			: 'Registro de ventas con recibo imprimible, salidas de caja y cierre de caja.'}
	</p>

	<div class="mt-6 flex flex-wrap gap-3">
		{#if data.rol === 'caja'}
			<a
				href={resolve('/ventas')}
				class="rounded-md bg-blue-600 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-blue-950/30 ring-white/25 hover:bg-blue-700"
			>
				Registrar venta e imprimir recibo
			</a>
			<a
				href={resolve('/salidas')}
				class="rounded-md bg-amber-500 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-amber-950/30 ring-white/25 hover:bg-amber-600"
			>
				Salidas de caja
			</a>
		{/if}
		<a
			href={resolve('/cierre-caja')}
			class="rounded-md bg-slate-800 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-slate-950/30 ring-white/25 hover:bg-slate-900"
		>
			{data.rol === 'administrador' ? 'Cierres de caja' : 'Cierre de caja'}
		</a>
		<a
			href={resolve('/productos')}
			class="rounded-md bg-slate-800 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-slate-950/30 ring-white/25 hover:bg-slate-900"
		>
			Productos
		</a>
		<a
			href={resolve('/precios-mayor')}
			class="rounded-md bg-emerald-600 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-emerald-950/30 ring-white/25 hover:bg-emerald-700"
		>
			Precios al mayor
		</a>
		<a
			href={resolve('/almacenes')}
			class="rounded-md bg-slate-800 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-slate-950/30 ring-white/25 hover:bg-slate-900"
		>
			Almacenes y transferencias
		</a>
		{#if data.rol === 'administrador'}
			<a
				href={resolve('/salidas')}
				class="rounded-md bg-amber-500 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-amber-950/30 ring-white/25 hover:bg-amber-600"
			>
				Salidas de caja
			</a>
			<a
				href={resolve('/reportes')}
				class="rounded-md bg-slate-800 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-slate-950/30 ring-white/25 hover:bg-slate-900"
			>
				Reportes
			</a>
			<a
				href={resolve('/usuarios')}
				class="rounded-md bg-slate-800 px-4 py-2 text-sm font-semibold text-white shadow-lg ring-1 shadow-slate-950/30 ring-white/25 hover:bg-slate-900"
			>
				Usuarios
			</a>
		{/if}
	</div>
</div>

{#if data.rol === 'administrador' && data.stockBajo.length > 0}
	<div class="mt-6 rounded-lg border border-amber-300 bg-amber-50 p-5">
		<div class="flex flex-wrap items-baseline justify-between gap-2">
			<h2 class="text-lg font-semibold text-amber-900">
				⚠ {data.stockBajo.length}
				{data.stockBajo.length === 1
					? 'producto necesita reposición'
					: 'productos necesitan reposición'}
			</h2>
			<a
				href="{resolve('/productos')}?stock=bajo"
				class="text-sm font-medium text-amber-900 underline hover:text-amber-950"
			>
				Ver todos
			</a>
		</div>
		<ul class="mt-3 divide-y divide-amber-200">
			{#each data.stockBajo.slice(0, 5) as producto (producto.id)}
				<li class="flex flex-wrap items-baseline justify-between gap-2 py-2 text-sm">
					<span class="font-medium text-amber-900">{producto.nombre}</span>
					<span class="text-amber-800">
						{producto.stock}
						{producto.stock === 1 ? 'unidad' : 'unidades'}
					</span>
				</li>
			{/each}
		</ul>
		{#if data.stockBajo.length > 5}
			<p class="mt-2 text-xs text-amber-800">
				y {data.stockBajo.length - 5}
				{data.stockBajo.length - 5 === 1 ? 'producto más' : 'productos más'}.
			</p>
		{/if}
	</div>
{/if}

<style>
	/* Fondo del inicio: la imagen va con un velo claro para mantener legible el texto. */
	.inicio-hero {
		background-image:
			linear-gradient(
				90deg,
				rgba(255, 255, 255, 0.6) 0%,
				rgba(255, 255, 255, 0.42) 55%,
				rgba(255, 255, 255, 0.25) 100%
			),
			var(--fondo-inicio);
		background-position: center right;
		background-repeat: no-repeat;
		background-size: cover;
	}
</style>
