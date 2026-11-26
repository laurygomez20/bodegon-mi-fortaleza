/*
 * Service worker de Bodegón Mi Fortaleza.
 *
 * Diseño deliberadamente conservador con datos: solo se guardan en caché los
 * archivos estáticos de la app (CSS/JS generados, iconos y el manifest).
 * Las páginas, las llamadas a /api/* y Supabase SIEMPRE van a la red, para no
 * mostrar ventas, stock o sesiones desactualizadas.
 */

const VERSION = 'bodegon-v1';
const CACHE = `${VERSION}-estaticos`;
const OFFLINE_URL = '/offline.html';
const PRECACHE = [
	OFFLINE_URL,
	'/manifest.webmanifest',
	'/icons/icon-192.png',
	'/icons/icon-512.png',
	'/icons/apple-touch-icon.png'
];

self.addEventListener('install', (event) => {
	event.waitUntil(
		caches
			.open(CACHE)
			.then((cache) => cache.addAll(PRECACHE))
			.then(() => self.skipWaiting())
	);
});

self.addEventListener('activate', (event) => {
	event.waitUntil(
		caches
			.keys()
			.then((claves) =>
				Promise.all(claves.filter((clave) => clave !== CACHE).map((clave) => caches.delete(clave)))
			)
			.then(() => self.clients.claim())
	);
});

function esEstatico(ruta) {
	return (
		ruta.startsWith('/_app/') ||
		ruta.startsWith('/icons/') ||
		ruta === '/manifest.webmanifest' ||
		ruta === '/favicon.svg' ||
		ruta === OFFLINE_URL
	);
}

self.addEventListener('fetch', (event) => {
	const { request } = event;
	const url = new URL(request.url);

	if (request.method !== 'GET') return;
	if (url.origin !== self.location.origin) return;

	// Nunca se interceptan datos del negocio ni autenticación.
	if (url.pathname.startsWith('/api/') || url.pathname.includes('/auth/')) return;

	// Navegación: siempre a la red. Si no hay conexión, se muestra una página propia.
	if (request.mode === 'navigate') {
		event.respondWith(fetch(request).catch(() => caches.match(OFFLINE_URL)));
		return;
	}

	if (esEstatico(url.pathname)) {
		event.respondWith(
			fetch(request)
				.then((respuesta) => {
					if (respuesta.ok && respuesta.type === 'basic') {
						const copia = respuesta.clone();
						caches.open(CACHE).then((cache) => cache.put(request, copia));
					}
					return respuesta;
				})
				.catch(() => caches.match(request))
		);
	}
});

self.addEventListener('message', (event) => {
	if (event.data === 'SKIP_WAITING') self.skipWaiting();
});
