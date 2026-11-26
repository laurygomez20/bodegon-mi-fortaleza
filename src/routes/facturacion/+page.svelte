<script lang="ts">
	import { resolve } from '$app/paths';
</script>

<div class="rounded-lg border border-slate-200 bg-white p-8">
	<h1 class="text-2xl font-bold text-slate-900">Facturación</h1>
	<p class="mt-2 text-slate-600">
		Esta sección se unificó con Ventas. Registrá la venta y tocá <strong>Imprimir recibo</strong> si el
		cliente necesita el comprobante.
	</p>
	<p class="mt-4">
		<a href={resolve('/ventas')} class="font-medium text-blue-600 hover:text-blue-800">
			Ir a Ventas →
		</a>
	</p>
</div>
