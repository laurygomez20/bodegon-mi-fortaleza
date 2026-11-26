/** Zona horaria del comercio (Venezuela, estado Táchira; UTC-4, sin horario de verano). */
export const ZONA_HORARIA = 'America/Caracas';

export function formatearMoneda(valor: number): string {
	// Pesos colombianos (COP), sin centavos: $ 2.500
	return new Intl.NumberFormat('es-CO', {
		style: 'currency',
		currency: 'COP',
		minimumFractionDigits: 0,
		maximumFractionDigits: 0
	}).format(valor);
}

/** Bolívares (VES), con dos decimales: Bs 1.234,50. */
export function formatearBolivares(valor: number): string {
	return new Intl.NumberFormat('es-VE', {
		style: 'currency',
		currency: 'VES',
		minimumFractionDigits: 2,
		maximumFractionDigits: 2
	}).format(valor);
}

/** Tasa de cambio: COP por bolívar, con hasta seis decimales. */
export function formatearTasa(valor: number): string {
	return new Intl.NumberFormat('es-CO', { maximumFractionDigits: 6 }).format(valor);
}

export function formatearFecha(iso: string): string {
	return new Date(iso).toLocaleDateString('es-AR', { timeZone: ZONA_HORARIA });
}

/** Cantidad con separador de miles y hasta dos decimales (para equivalencias). */
export function formatearCantidad(valor: number): string {
	return new Intl.NumberFormat('es-CO', { maximumFractionDigits: 2 }).format(valor);
}

export function formatearFechaHora(iso: string): string {
	return new Date(iso).toLocaleString('es-AR', {
		dateStyle: 'short',
		timeStyle: 'short',
		timeZone: ZONA_HORARIA
	});
}

/** Fecha (YYYY-MM-DD) del instante dado en la zona horaria del comercio. */
export function fechaLocal(fecha: Date): string {
	const partes = new Intl.DateTimeFormat('en-US', {
		timeZone: ZONA_HORARIA,
		year: 'numeric',
		month: '2-digit',
		day: '2-digit'
	}).formatToParts(fecha);
	const obtener = (tipo: string) => partes.find((parte) => parte.type === tipo)?.value ?? '';
	return `${obtener('year')}-${obtener('month')}-${obtener('day')}`;
}

/** Inicio del día (00:00 en Venezuela) que contiene al instante dado. */
export function inicioDelDia(fecha: Date): Date {
	return new Date(`${fechaLocal(fecha)}T00:00:00-04:00`);
}

export const UN_DIA_MS = 24 * 60 * 60 * 1000;
