<script lang="ts">
	import { onMount } from 'svelte';
	import { invalidateAll } from '$app/navigation';
	import { resolve } from '$app/paths';
	import { page } from '$app/state';
	import './layout.css';
	import favicon from '#lib/assets/favicon.svg';
	import logoLocal from '#lib/assets/logo-local.jpeg';
	import fondoApp from '#lib/assets/fondo-app.jpeg';
	import type { LayoutProps } from './$types';

	let { data, children }: LayoutProps = $props();

	// En pantallas chicas el mismo checkbox abre/cierra el menú lateral.
	let menuAbierto = $state(false);

	const CLAVE_NOTIFICADOS = 'stock-bajo-notificados';
	const INTERVALO_AVISOS = 60_000;

	type Permiso = NotificationPermission | 'no-soportado';
	let permiso = $state<Permiso>('default');

	type Ruta =
		| '/'
		| '/ventas'
		| '/salidas'
		| '/cierre-caja'
		| '/cuentas-por-cobrar'
		| '/cambio-moneda'
		| '/precios-mayor'
		| '/productos'
		| '/almacenes'
		| '/reportes'
		| '/usuarios';

	type Seccion = {
		ruta: Ruta;
		etiqueta: string;
		icono: string;
		soloCaja?: boolean;
		soloAdmin?: boolean;
	};

	const secciones: Seccion[] = [
		{ ruta: '/', etiqueta: 'Inicio', icono: 'inicio' },
		{ ruta: '/ventas', etiqueta: 'Ventas', icono: 'ventas', soloCaja: true },
		{ ruta: '/salidas', etiqueta: 'Salidas de caja', icono: 'salidas' },
		{ ruta: '/cierre-caja', etiqueta: 'Cierre de caja', icono: 'cierre' },
		{ ruta: '/cuentas-por-cobrar', etiqueta: 'Cuentas por cobrar', icono: 'cobrar' },
		{ ruta: '/cambio-moneda', etiqueta: 'Cambio de moneda', icono: 'moneda' },
		{ ruta: '/precios-mayor', etiqueta: 'Precios al mayor', icono: 'precios' },
		{ ruta: '/productos', etiqueta: 'Productos', icono: 'productos' },
		{ ruta: '/almacenes', etiqueta: 'Almacenes', icono: 'almacenes' },
		{ ruta: '/reportes', etiqueta: 'Reportes', icono: 'reportes', soloAdmin: true },
		{ ruta: '/usuarios', etiqueta: 'Usuarios', icono: 'usuarios', soloAdmin: true }
	];

	const enlaces = $derived(
		secciones.filter(
			(seccion) =>
				(!seccion.soloCaja || data.rol === 'caja') &&
				(!seccion.soloAdmin || data.rol === 'administrador')
		)
	);

	const etiquetaRol = $derived(
		data.rol === 'administrador' ? 'Administrador' : data.rol === 'caja' ? 'Caja' : null
	);

	function rutaActiva(ruta: Ruta): boolean {
		return page.url.pathname === resolve(ruta);
	}

	/** Cierra el cajón lateral al tocar un enlace, solo en tablet/teléfono. */
	function alNavegar() {
		if (typeof window !== 'undefined' && window.innerWidth <= 900) menuAbierto = false;
	}

	function soportaNotificaciones(): boolean {
		return typeof window !== 'undefined' && 'Notification' in window;
	}

	function leerNotificados(): Set<string> {
		try {
			const guardado = JSON.parse(localStorage.getItem(CLAVE_NOTIFICADOS) ?? '[]');
			return new Set(
				Array.isArray(guardado) ? guardado.filter((id): id is string => typeof id === 'string') : []
			);
		} catch {
			return new Set();
		}
	}

	function guardarNotificados(ids: Set<string>) {
		try {
			localStorage.setItem(CLAVE_NOTIFICADOS, JSON.stringify([...ids]));
		} catch {
			// Si el navegador bloquea localStorage, se pierde el historial: se avisa igual.
		}
	}

	/**
	 * Consulta los productos en alerta y avisa solo por los que todavía no se
	 * habían notificado. Los que ya se repusieron se olvidan, así vuelve a
	 * avisar si el stock baja del mínimo otra vez.
	 */
	async function revisarStock() {
		if (data.rol !== 'administrador' || !soportaNotificaciones()) return;
		if (Notification.permission !== 'granted') {
			permiso = Notification.permission;
			return;
		}

		try {
			const respuesta = await fetch('/api/stock-bajo');
			if (!respuesta.ok) return;

			const { productos } = (await respuesta.json()) as {
				productos: { id: string; nombre: string; stock: number }[];
			};

			const actuales = new Set(productos.map((producto) => producto.id));
			const notificados = leerNotificados();
			const nuevos = productos.filter((producto) => !notificados.has(producto.id));
			const huboCambios = nuevos.length > 0 || [...notificados].some((id) => !actuales.has(id));

			if (nuevos.length > 0) {
				const titulo =
					nuevos.length === 1 ? '⚠ Stock bajo' : `⚠ ${nuevos.length} productos con stock bajo`;
				const cuerpo = nuevos
					.map(
						(producto) =>
							`${producto.nombre}: ${producto.stock} ${
								producto.stock === 1 ? 'unidad' : 'unidades'
							}`
					)
					.join('\n');

				new Notification(titulo, { body: cuerpo, icon: favicon, tag: 'stock-bajo' });
				for (const producto of productos) notificados.add(producto.id);
			}

			for (const id of [...notificados]) {
				if (!actuales.has(id)) notificados.delete(id);
			}
			guardarNotificados(notificados);

			// Refresca la insignia del encabezado y el panel del inicio.
			if (huboCambios) await invalidateAll();
		} catch {
			// Un fallo de red no debe interrumpir la navegación.
		}
	}

	async function activarAvisos() {
		if (!soportaNotificaciones()) return;
		permiso = await Notification.requestPermission();
		if (permiso === 'granted') await revisarStock();
	}

	// PWA: el service worker se registra solo en producción para que el modo
	// desarrollo no sirva archivos en caché y siempre muestre los cambios.
	onMount(() => {
		if (import.meta.env.DEV || typeof navigator === 'undefined' || !('serviceWorker' in navigator))
			return;
		void navigator.serviceWorker.register('/sw.js').catch(() => {
			// Si el navegador lo bloquea, la app sigue funcionando como web normal.
		});
	});

	onMount(() => {
		if (data.rol !== 'administrador') return;

		if (!soportaNotificaciones()) {
			permiso = 'no-soportado';
			return;
		}

		permiso = Notification.permission;

		if (permiso === 'granted') {
			void revisarStock();
			const intervalo = setInterval(() => void revisarStock(), INTERVALO_AVISOS);
			return () => clearInterval(intervalo);
		}
	});
</script>

<svelte:head>
	<link rel="icon" href={favicon} />
</svelte:head>

{#snippet icono(nombre: string)}
	<svg
		class="icono"
		viewBox="0 0 24 24"
		fill="none"
		stroke="currentColor"
		stroke-width="1.8"
		stroke-linecap="round"
		stroke-linejoin="round"
		aria-hidden="true"
		focusable="false"
	>
		{#if nombre === 'inicio'}
			<path d="M3 10.5 12 3l9 7.5" />
			<path d="M5.5 9.5V21h13V9.5" />
			<path d="M9.5 21v-6h5v6" />
		{:else if nombre === 'ventas'}
			<circle cx="9" cy="20" r="1.4" />
			<circle cx="18" cy="20" r="1.4" />
			<path d="M3 4h2l2.2 11.2a1.5 1.5 0 0 0 1.5 1.2h8.6a1.5 1.5 0 0 0 1.5-1.2L21 8H6" />
		{:else if nombre === 'salidas'}
			<path d="M6 3h12v18l-3-2-3 2-3-2-3 2V3Z" />
			<path d="M9 8h6M9 12h6" />
		{:else if nombre === 'cierre'}
			<rect x="4" y="3" width="16" height="18" rx="2" />
			<path d="M8 7h8M8 11h2m4 0h2M8 15h2m4 0h2M8 19h2m4 0h2" />
		{:else if nombre === 'cobrar'}
			<path d="M3 7a2 2 0 0 1 2-2h13a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z" />
			<path d="M3 9h16" />
			<circle cx="16" cy="13.5" r="1.4" />
		{:else if nombre === 'moneda'}
			<path d="M4 8h13l-3-3" />
			<path d="M20 16H7l3 3" />
		{:else if nombre === 'precios'}
			<path d="M20.5 13.5 13 21a2 2 0 0 1-2.8 0L3 13.8V3h10.8l6.7 6.7a2.8 2.8 0 0 1 0 3.8Z" />
			<circle cx="8" cy="8" r="1.3" />
		{:else if nombre === 'productos'}
			<path d="m12 3 9 4.5v9L12 21l-9-4.5v-9L12 3Z" />
			<path d="M3 7.5 12 12l9-4.5M12 12v9" />
		{:else if nombre === 'almacenes'}
			<path d="M3 21V9l9-5 9 5v12" />
			<path d="M7 21v-7h10v7" />
			<path d="M7 17h10" />
		{:else if nombre === 'reportes'}
			<path d="M4 20h16" />
			<rect x="6" y="11" width="3" height="7" rx="1" />
			<rect x="11" y="7" width="3" height="11" rx="1" />
			<rect x="16" y="4" width="3" height="14" rx="1" />
		{:else if nombre === 'usuarios'}
			<circle cx="9" cy="8" r="3.2" />
			<path d="M3 20c0-3.3 2.7-6 6-6s6 2.7 6 6" />
			<path d="M16 5.2a3.2 3.2 0 0 1 0 5.6M18 14.5c1.8.8 3 2.5 3 4.5" />
		{/if}
	</svg>
{/snippet}

<input
	id="sidebar-toggle"
	class="sidebar-toggle"
	type="checkbox"
	bind:checked={menuAbierto}
	aria-label="Abrir o cerrar el menú de navegación"
/>

<div class="app-shell">
	{#if data.email}
		<aside class="sidebar" aria-label="Navegación principal">
			<div class="sidebar-top">
				<a
					href={resolve('/')}
					class="marca"
					aria-label="Bodegón Mi Fortaleza · Inicio"
					onclick={alNavegar}
				>
					<img src={logoLocal} alt="" class="marca-logo" />
					<span class="marca-texto">
						<strong>Bodegón</strong>
						<small>Mi Fortaleza</small>
					</span>
				</a>
				<label
					for="sidebar-toggle"
					class="boton-colapso"
					title="Colapsar o expandir la barra lateral"
					aria-label="Colapsar o expandir la barra lateral"
				>
					<svg
						class="icono-colapso"
						viewBox="0 0 24 24"
						fill="none"
						stroke="currentColor"
						stroke-width="1.8"
						stroke-linecap="round"
						stroke-linejoin="round"
						aria-hidden="true"
					>
						<path d="m13 6-6 6 6 6" />
						<path d="m19 6-6 6 6 6" />
					</svg>
				</label>
			</div>

			<nav class="sidebar-nav">
				{#each enlaces as seccion (seccion.ruta)}
					<a
						href={resolve(seccion.ruta)}
						class="enlace tooltip-colapsado"
						class:activo={rutaActiva(seccion.ruta)}
						data-titulo={seccion.etiqueta}
						aria-current={rutaActiva(seccion.ruta) ? 'page' : undefined}
						onclick={alNavegar}
					>
						<span class="enlace-icono">{@render icono(seccion.icono)}</span>
						<span class="enlace-texto">{seccion.etiqueta}</span>
						{#if seccion.ruta === '/productos' && data.rol === 'administrador' && data.stockBajo.length > 0}
							<span
								class="contador"
								title="Productos con stock bajo"
								aria-label={`${data.stockBajo.length} productos con stock bajo`}
							>
								{data.stockBajo.length}
							</span>
						{/if}
					</a>
				{/each}
			</nav>

			<div class="sidebar-footer">
				{#if data.rol === 'administrador' && permiso === 'default'}
					<button
						type="button"
						onclick={activarAvisos}
						class="boton-avisos tooltip-colapsado"
						data-titulo="Activar avisos de stock"
						title="Recibir avisos del navegador cuando un producto tenga stock bajo"
					>
						<svg
							class="icono"
							viewBox="0 0 24 24"
							fill="none"
							stroke="currentColor"
							stroke-width="1.8"
							stroke-linecap="round"
							stroke-linejoin="round"
							aria-hidden="true"
						>
							<path d="M18 8a6 6 0 1 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9" />
							<path d="M10 21h4" />
						</svg>
						<span class="texto-footer">Activar avisos</span>
					</button>
				{:else if data.rol === 'administrador' && permiso === 'denied'}
					<span
						class="aviso-denegado texto-footer"
						title="Los avisos están bloqueados para este sitio en el navegador"
					>
						🔕 Avisos bloqueados
					</span>
				{/if}

				{#if data.rol === 'administrador' && data.stockBajo.length > 0}
					<a
						href="{resolve('/productos')}?stock=bajo"
						class="aviso-stock tooltip-colapsado"
						data-titulo={`Stock bajo: ${data.stockBajo.length}`}
						title="Ver productos con stock bajo"
					>
						<svg
							class="icono"
							viewBox="0 0 24 24"
							fill="none"
							stroke="currentColor"
							stroke-width="1.8"
							stroke-linecap="round"
							stroke-linejoin="round"
							aria-hidden="true"
						>
							<path
								d="M10.3 3.9 2.6 17a2 2 0 0 0 1.7 3h15.4a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0Z"
							/>
							<path d="M12 9v4M12 17h.01" />
						</svg>
						<span class="texto-footer">Stock bajo: {data.stockBajo.length}</span>
					</a>
				{/if}

				<span class="datos-usuario texto-footer">
					{#if data.nombre}
						{[data.nombre, data.apellido].filter(Boolean).join(' ')}
					{:else}
						{data.email}
					{/if}
					<span class="rol-usuario">· <span class="capitalize">{data.rol}</span></span>
				</span>

				<form method="POST" action={resolve('/logout')} class="form-salir">
					<button
						type="submit"
						class="boton-salir tooltip-colapsado"
						data-titulo="Cerrar sesión"
						title="Cerrar sesión"
					>
						<svg
							class="icono"
							viewBox="0 0 24 24"
							fill="none"
							stroke="currentColor"
							stroke-width="1.8"
							stroke-linecap="round"
							stroke-linejoin="round"
							aria-hidden="true"
						>
							<path d="M10 4H6a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h4" />
							<path d="m15 16 4-4-4-4" />
							<path d="M19 12H9" />
						</svg>
						<span class="texto-footer">Cerrar sesión</span>
					</button>
				</form>
			</div>
		</aside>
	{/if}

	<!-- En tablet/teléfono, tocar fuera cierra el menú; en escritorio no se ve. -->
	<label for="sidebar-toggle" class="cortina-sidebar" aria-label="Cerrar menú"></label>

	<div class="contenido-principal" style={`--fondo-app: url("${fondoApp}")`}>
		{#if data.email}
			<header class="barra-movil">
				<label
					for="sidebar-toggle"
					class="boton-menu-movil"
					aria-label="Abrir menú de navegación"
					title="Abrir menú"
				>
					<svg
						class="icono"
						viewBox="0 0 24 24"
						fill="none"
						stroke="currentColor"
						stroke-width="1.8"
						stroke-linecap="round"
						aria-hidden="true"
					>
						<path d="M4 7h16M4 12h16M4 17h16" />
					</svg>
				</label>
				<span class="barra-movil-titulo">Bodegón Mi Fortaleza</span>
				{#if etiquetaRol}
					<span class="barra-movil-rol">{etiquetaRol}</span>
				{/if}
			</header>
		{/if}

		<div class="panel-centro">
			{#if etiquetaRol}
				<header class="cabecera-rol" aria-label="Rol del usuario">
					<span class="etiqueta-rol" data-rol={data.rol}>
						<svg
							class="icono-rol"
							viewBox="0 0 24 24"
							fill="none"
							stroke="currentColor"
							stroke-width="1.8"
							stroke-linecap="round"
							stroke-linejoin="round"
							aria-hidden="true"
						>
							<circle cx="12" cy="8" r="3.5" />
							<path d="M5 20c0-3.5 3.1-6 7-6s7 2.5 7 6" />
						</svg>
						<span>Rol activo:</span>
						<strong>{etiquetaRol}</strong>
					</span>
				</header>
			{/if}

			<main class="mx-auto max-w-4xl px-4 pt-4 pb-8">
				{@render children()}
			</main>
		</div>
	</div>
</div>

<style>
	/* Sidebar oscura: el colapso y los tooltips son solo HTML + CSS. */
	.sidebar-toggle {
		position: absolute;
		width: 1px;
		height: 1px;
		opacity: 0;
	}

	.app-shell {
		display: flex;
		min-height: 100vh;
		background: #e7e9e6;
	}

	.sidebar {
		position: sticky;
		top: 0;
		z-index: 40;
		display: flex;
		flex: 0 0 260px;
		flex-direction: column;
		width: 260px;
		height: 100vh;
		color: #e2e8f0;
		background: linear-gradient(180deg, #0c3b89 0%, #08295e 55%, #061b3d 100%);
		box-shadow: 8px 0 30px -20px rgba(6, 27, 61, 0.75);
		transition:
			width 280ms ease,
			flex-basis 280ms ease;
	}

	.sidebar::before {
		content: '';
		position: absolute;
		inset: 0;
		pointer-events: none;
		background: radial-gradient(circle at 15% 0%, rgba(2, 146, 97, 0.22), transparent 55%);
	}

	.sidebar > * {
		position: relative;
		z-index: 1;
	}

	.contenido-principal {
		flex: 1;
		min-width: 0;
		/* La foto queda solo en los márgenes; el contenido va en una hoja blanca. */
		padding: 16px clamp(10px, 3vw, 44px);
		background-color: #e7e9e6;
		background-image:
			linear-gradient(rgba(231, 233, 230, 0.15), rgba(231, 233, 230, 0.15)), var(--fondo-app);
		background-position: center;
		background-repeat: no-repeat;
		background-size: cover;
		background-attachment: fixed;
	}

	/* Hoja central blanca: la imagen de fondo se ve únicamente a los lados. */
	.panel-centro {
		position: relative;
		max-width: 1040px;
		min-height: calc(100vh - 32px);
		margin: 0 auto;
		border: 1px solid rgba(171, 180, 170, 0.45);
		border-radius: 16px;
		/* Franja superior con la paleta; el contenido sigue siendo blanco. */
		background: linear-gradient(180deg, #eef0ed 0, #fff 120px);
		box-shadow: 0 24px 60px -30px rgba(6, 27, 61, 0.5);
	}

	.panel-centro::before {
		content: '';
		position: absolute;
		top: 0;
		right: 0;
		left: 0;
		height: 4px;
		border-radius: 16px 16px 0 0;
		background: linear-gradient(90deg, #0c3b89 0%, #029261 50%, #f26d20 100%);
	}

	/* Nombre del rol centrado arriba de cada sección. */
	.cabecera-rol {
		display: flex;
		justify-content: center;
		padding: 14px 16px 0;
	}

	.etiqueta-rol {
		display: inline-flex;
		align-items: center;
		gap: 8px;
		padding: 6px 14px;
		border: 1px solid rgba(12, 59, 137, 0.25);
		border-radius: 9999px;
		color: #303c4b;
		background: rgba(255, 255, 255, 0.92);
		box-shadow: 0 4px 14px -6px rgba(6, 27, 61, 0.3);
		font-size: 0.8rem;
		backdrop-filter: blur(6px);
	}

	.etiqueta-rol strong {
		font-weight: 700;
	}

	.icono-rol {
		width: 16px;
		height: 16px;
	}

	.etiqueta-rol[data-rol='administrador'] {
		border-color: rgba(216, 118, 11, 0.5);
		color: #a06009;
	}

	.etiqueta-rol[data-rol='administrador'] .icono-rol {
		color: #f26d20;
	}

	.etiqueta-rol[data-rol='caja'] {
		border-color: rgba(12, 59, 137, 0.4);
		color: #0c3b89;
	}

	.sidebar-top {
		display: flex;
		align-items: center;
		justify-content: space-between;
		gap: 8px;
		padding: 16px 14px;
		border-bottom: 1px solid rgba(148, 163, 184, 0.14);
	}

	.marca {
		display: flex;
		align-items: center;
		gap: 10px;
		min-width: 0;
		color: inherit;
		text-decoration: none;
	}

	.marca-logo {
		flex: 0 0 38px;
		width: 38px;
		height: 38px;
		padding: 3px;
		border-radius: 10px;
		background: #fff;
		object-fit: contain;
	}

	.marca-texto {
		display: flex;
		flex-direction: column;
		max-width: 160px;
		overflow: hidden;
		line-height: 1.15;
		white-space: nowrap;
		opacity: 1;
		transition:
			opacity 180ms ease,
			max-width 280ms ease,
			transform 180ms ease;
	}

	.marca-texto strong {
		color: #fff;
		font-size: 0.95rem;
		font-weight: 700;
		letter-spacing: -0.01em;
	}

	.marca-texto small {
		color: #94a3b8;
		font-size: 0.68rem;
	}

	.boton-colapso {
		display: grid;
		flex: 0 0 30px;
		place-items: center;
		width: 30px;
		height: 30px;
		border-radius: 8px;
		color: #94a3b8;
		cursor: pointer;
		transition:
			background-color 180ms ease,
			color 180ms ease;
	}

	.boton-colapso:hover {
		color: #fff;
		background: rgba(148, 163, 184, 0.14);
	}

	.sidebar-toggle:focus-visible ~ .app-shell .boton-colapso {
		outline: 2px solid #f26d20;
		outline-offset: 2px;
	}

	.icono-colapso {
		width: 18px;
		height: 18px;
		transition: transform 280ms ease;
	}

	.sidebar-nav {
		flex: 1;
		padding: 12px 10px;
	}

	.enlace {
		position: relative;
		display: flex;
		align-items: center;
		gap: 12px;
		min-height: 44px;
		padding: 0 12px;
		border-radius: 10px;
		color: #94a3b8;
		font-size: 0.875rem;
		font-weight: 500;
		text-decoration: none;
		transition:
			background-color 180ms ease,
			color 180ms ease,
			padding 280ms ease;
	}

	.enlace:hover {
		color: #f8fafc;
		background: rgba(148, 163, 184, 0.12);
	}

	.enlace.activo {
		color: #fff;
		background: linear-gradient(90deg, rgba(2, 146, 97, 0.42), rgba(2, 146, 97, 0.08));
		box-shadow: inset 3px 0 0 #f26d20;
	}

	.enlace-icono {
		display: grid;
		flex: 0 0 20px;
		place-items: center;
	}

	.icono {
		width: 20px;
		height: 20px;
	}

	.enlace-texto {
		max-width: 180px;
		overflow: hidden;
		white-space: nowrap;
		opacity: 1;
		transition:
			opacity 180ms ease,
			max-width 280ms ease,
			transform 180ms ease;
	}

	.contador {
		min-width: 22px;
		margin-left: auto;
		padding: 1px 6px;
		border-radius: 9999px;
		color: #f8a85f;
		background: rgba(242, 109, 32, 0.2);
		font-size: 0.68rem;
		font-weight: 700;
		text-align: center;
	}

	/* Tooltip: aparece solo con la barra colapsada, con transición suave. */
	.tooltip-colapsado::after {
		content: attr(data-titulo);
		position: absolute;
		top: 50%;
		left: calc(100% + 14px);
		z-index: 60;
		padding: 6px 10px;
		border-radius: 8px;
		color: #1e2733;
		background: #f7f8f6;
		box-shadow: 0 10px 25px -8px rgba(2, 6, 23, 0.45);
		font-size: 0.75rem;
		font-weight: 600;
		white-space: nowrap;
		opacity: 0;
		transform: translateY(-50%) translateX(-6px);
		transition:
			opacity 180ms ease,
			transform 180ms ease;
		pointer-events: none;
	}

	.sidebar-toggle:checked ~ .app-shell .tooltip-colapsado:hover::after,
	.sidebar-toggle:checked ~ .app-shell .tooltip-colapsado:focus-visible::after {
		opacity: 1;
		transform: translateY(-50%) translateX(0);
	}

	.sidebar-toggle:checked ~ .app-shell .sidebar {
		width: 76px;
		flex-basis: 76px;
	}

	.sidebar-toggle:checked ~ .app-shell .sidebar-top {
		flex-direction: column;
		padding: 14px 10px;
	}

	.sidebar-toggle:checked ~ .app-shell .marca-texto,
	.sidebar-toggle:checked ~ .app-shell .enlace-texto {
		max-width: 0;
		opacity: 0;
		transform: translateX(-6px);
	}

	.sidebar-toggle:checked ~ .app-shell .enlace {
		justify-content: center;
		padding: 0;
	}

	.sidebar-toggle:checked ~ .app-shell .contador {
		top: 4px;
		right: 6px;
		min-width: 16px;
		margin: 0;
		padding: 0 4px;
		font-size: 0.6rem;
	}

	.sidebar-toggle:checked ~ .app-shell .icono-colapso {
		transform: rotate(180deg);
	}

	.sidebar-toggle:checked ~ .app-shell .texto-footer {
		max-width: 0;
		opacity: 0;
	}

	.sidebar-footer {
		display: flex;
		flex-direction: column;
		gap: 8px;
		margin-top: auto;
		padding: 12px 10px;
		border-top: 1px solid rgba(148, 163, 184, 0.14);
	}

	.boton-avisos,
	.aviso-stock,
	.boton-salir {
		position: relative;
		display: flex;
		align-items: center;
		gap: 8px;
		width: 100%;
		min-height: 36px;
		padding: 0 10px;
		border-radius: 9px;
		font-size: 0.75rem;
		font-weight: 600;
		text-decoration: none;
		cursor: pointer;
		transition:
			background-color 180ms ease,
			border-color 180ms ease,
			color 180ms ease;
	}

	.boton-avisos {
		border: 1px solid rgba(242, 109, 32, 0.35);
		color: #f8a85f;
		background: rgba(242, 109, 32, 0.1);
	}

	.boton-avisos:hover {
		background: rgba(242, 109, 32, 0.2);
	}

	.aviso-denegado {
		display: block;
		max-width: 100%;
		overflow: hidden;
		color: #64748b;
		font-size: 0.7rem;
		white-space: nowrap;
		opacity: 1;
		transition:
			opacity 180ms ease,
			max-width 280ms ease;
	}

	.aviso-stock {
		border: 1px solid rgba(242, 109, 32, 0.3);
		color: #f8a85f;
		background: rgba(242, 109, 32, 0.14);
	}

	.aviso-stock:hover {
		background: rgba(242, 109, 32, 0.24);
	}

	.datos-usuario {
		display: block;
		max-width: 100%;
		overflow: hidden;
		padding: 4px 10px;
		color: #cbd5e1;
		font-size: 0.72rem;
		line-height: 1.35;
		white-space: nowrap;
		opacity: 1;
		transition:
			opacity 180ms ease,
			max-width 280ms ease;
	}

	.rol-usuario {
		color: #64748b;
	}

	.form-salir {
		width: 100%;
	}

	.boton-salir {
		border: 1px solid rgba(148, 163, 184, 0.2);
		color: #cbd5e1;
		background: transparent;
	}

	.boton-salir:hover {
		border-color: rgba(225, 39, 40, 0.5);
		color: #f58283;
		background: rgba(225, 39, 40, 0.1);
	}

	.sidebar-toggle:checked ~ .app-shell .boton-avisos,
	.sidebar-toggle:checked ~ .app-shell .aviso-stock,
	.sidebar-toggle:checked ~ .app-shell .boton-salir {
		justify-content: center;
		padding: 0;
	}

	/* Barra superior y cortina: se activan recién en tablet/teléfono. */
	.barra-movil,
	.cortina-sidebar {
		display: none;
	}

	.boton-menu-movil {
		transition: background-color 150ms ease;
	}

	@media (min-width: 901px) and (max-width: 1120px) {
		.sidebar {
			flex-basis: 224px;
			width: 224px;
		}

		.contenido-principal {
			padding: 12px;
		}
	}

	@media (max-width: 900px) {
		.app-shell {
			display: block;
		}

		.sidebar {
			position: fixed;
			inset: 0 auto 0 0;
			z-index: 60;
			width: min(86vw, 310px);
			flex-basis: auto;
			height: 100vh;
			height: 100dvh;
			overflow-y: auto;
			transform: translateX(-102%);
			transition: transform 250ms ease;
			-webkit-overflow-scrolling: touch;
		}

		.boton-colapso {
			display: none;
		}

		.barra-movil {
			position: sticky;
			top: 0;
			z-index: 30;
			display: flex;
			align-items: center;
			gap: 10px;
			min-height: 56px;
			margin: -10px -10px 10px;
			padding: 6px 12px;
			color: #fff;
			background: #0c3b89;
			box-shadow: 0 6px 20px -12px rgba(6, 27, 61, 0.8);
		}

		.boton-menu-movil {
			display: grid;
			flex: 0 0 44px;
			place-items: center;
			width: 44px;
			height: 44px;
			border-radius: 10px;
			color: #fff;
			cursor: pointer;
		}

		.boton-menu-movil:active {
			background: rgba(255, 255, 255, 0.18);
		}

		.barra-movil-titulo {
			min-width: 0;
			overflow: hidden;
			font-size: 0.9rem;
			font-weight: 700;
			text-overflow: ellipsis;
			white-space: nowrap;
		}

		.barra-movil-rol {
			margin-left: auto;
			padding: 4px 8px;
			border: 1px solid rgba(255, 255, 255, 0.35);
			border-radius: 9999px;
			font-size: 0.68rem;
			font-weight: 700;
			white-space: nowrap;
		}

		.cortina-sidebar {
			display: block;
			position: fixed;
			inset: 0;
			z-index: 50;
			background: rgba(6, 27, 61, 0.55);
			opacity: 0;
			pointer-events: none;
			transition: opacity 200ms ease;
		}

		.sidebar-toggle:checked ~ .app-shell .sidebar {
			transform: translateX(0);
		}

		.sidebar-toggle:checked ~ .app-shell .cortina-sidebar {
			opacity: 1;
			pointer-events: auto;
		}

		/* En móvil el checkbox ABRE el menú: se revierten las reglas de colapso. */
		.sidebar-toggle:checked ~ .app-shell .sidebar-top {
			flex-direction: row;
			padding: 16px 14px;
		}

		.sidebar-toggle:checked ~ .app-shell .marca-texto,
		.sidebar-toggle:checked ~ .app-shell .enlace-texto {
			max-width: 180px;
			opacity: 1;
			transform: none;
		}

		.sidebar-toggle:checked ~ .app-shell .enlace {
			justify-content: flex-start;
			padding: 0 12px;
		}

		.sidebar-toggle:checked ~ .app-shell .contador {
			min-width: 22px;
			margin-left: auto;
			padding: 1px 6px;
			font-size: 0.68rem;
		}

		.sidebar-toggle:checked ~ .app-shell .icono-colapso {
			transform: none;
		}

		.sidebar-toggle:checked ~ .app-shell .texto-footer {
			max-width: 100%;
			opacity: 1;
		}

		.sidebar-toggle:checked ~ .app-shell .boton-avisos,
		.sidebar-toggle:checked ~ .app-shell .aviso-stock,
		.sidebar-toggle:checked ~ .app-shell .boton-salir {
			justify-content: flex-start;
			padding: 0 10px;
		}

		.contenido-principal {
			padding: 10px;
			background-attachment: scroll;
		}

		.panel-centro {
			min-height: calc(100vh - 20px);
			min-height: calc(100dvh - 20px);
			border-radius: 12px;
		}

		main {
			padding-inline: 12px !important;
		}

		.enlace,
		.boton-avisos,
		.aviso-stock,
		.boton-salir {
			min-height: 48px;
		}
	}

	@media (prefers-reduced-motion: reduce) {
		.sidebar,
		.icono-colapso,
		.enlace,
		.enlace-texto,
		.marca-texto,
		.texto-footer,
		.datos-usuario,
		.aviso-denegado,
		.tooltip-colapsado::after {
			transition: none;
		}
	}
</style>
