/** Medios con los que se puede registrar una venta (o un fiado). */
export type MedioPago =
	'efectivo' | 'tarjeta' | 'transferencia' | 'movil' | 'nequi' | 'bancolombia' | 'credito';

/** Medios de pago reales. NO incluye crédito: los fiados no son ventas. */
export const MEDIOS_PAGO: { valor: MedioPago; etiqueta: string }[] = [
	{ valor: 'efectivo', etiqueta: 'Efectivo' },
	{ valor: 'tarjeta', etiqueta: 'Tarjeta' },
	{ valor: 'transferencia', etiqueta: 'Transferencia' },
	{ valor: 'movil', etiqueta: 'Pago móvil' },
	{ valor: 'nequi', etiqueta: 'Nequi' },
	{ valor: 'bancolombia', etiqueta: 'Bancolombia' }
];

/** Opciones del selector de Ventas: el fiado se factura aparte en la base. */
export const MEDIOS_PAGO_FACTURACION: { valor: MedioPago; etiqueta: string }[] = [
	...MEDIOS_PAGO,
	{ valor: 'credito', etiqueta: 'Crédito / fiado' }
];

/**
 * Los gastos de caja todavía se registran solo con los medios clásicos:
 * la función `registrar_salida_caja` de Supabase no acepta los nuevos.
 */
/** Medios a los que se les calcula el equivalente en bolívares al facturar. */
export const MEDIOS_CON_TASA: MedioPago[] = ['tarjeta', 'transferencia', 'movil'];

export function medioConTasa(medio: string): boolean {
	return MEDIOS_CON_TASA.some((opcion) => opcion === medio);
}

export const MEDIOS_PAGO_SALIDA: { valor: MedioPago; etiqueta: string }[] = [
	{ valor: 'efectivo', etiqueta: 'Efectivo' },
	{ valor: 'tarjeta', etiqueta: 'Tarjeta' },
	{ valor: 'transferencia', etiqueta: 'Transferencia' }
];

export function etiquetaMedio(medio: string): string {
	return MEDIOS_PAGO_FACTURACION.find((m) => m.valor === medio)?.etiqueta ?? medio;
}

export function esMedioPago(valor: string): valor is MedioPago {
	return MEDIOS_PAGO_FACTURACION.some((medio) => medio.valor === valor);
}

export function esMedioPagoSalida(valor: string): boolean {
	return MEDIOS_PAGO_SALIDA.some((medio) => medio.valor === valor);
}

/** Formas de vender un producto. El stock siempre se guarda en unidades. */
export type Presentacion = 'unidad' | 'bulto' | 'caja';

/** Presentaciones que pueden quedar guardadas en una venta (incluye bandeja al mayor). */
export type PresentacionVenta = Presentacion | 'bandeja';

export const PRESENTACIONES: { valor: Presentacion; etiqueta: string; plural: string }[] = [
	{ valor: 'unidad', etiqueta: 'Unidad', plural: 'unidades' },
	{ valor: 'bulto', etiqueta: 'Bulto', plural: 'bultos' },
	{ valor: 'caja', etiqueta: 'Caja', plural: 'cajas' }
];

export function esPresentacion(valor: string): valor is Presentacion {
	return valor === 'unidad' || valor === 'bulto' || valor === 'caja';
}

export function esPresentacionVenta(valor: string): valor is PresentacionVenta {
	return esPresentacion(valor) || valor === 'bandeja';
}

/** Nombre de la presentación en singular o plural («1 bulto», «2 bultos»). */
export function etiquetaPresentacion(presentacion: PresentacionVenta, cantidad = 1): string {
	if (presentacion === 'bandeja') return cantidad === 1 ? 'bandeja' : 'bandejas';
	const opcion = PRESENTACIONES.find((p) => p.valor === presentacion);
	if (!opcion) return presentacion;
	return cantidad === 1 ? opcion.etiqueta.toLowerCase() : opcion.plural;
}

/** Cuántas unidades descuenta del stock una presentación del producto. */
export function unidadesPorPresentacion(
	producto: { unidades_por_bulto: number; unidades_por_caja: number },
	presentacion: Presentacion
): number {
	if (presentacion === 'bulto') return Math.max(1, Number(producto.unidades_por_bulto) || 1);
	if (presentacion === 'caja') return Math.max(1, Number(producto.unidades_por_caja) || 1);
	return 1;
}

export interface VentaItem {
	venta_id?: number;
	producto_id: string | null;
	nombre: string;
	cantidad: number;
	precio_unitario: number;
	presentacion: PresentacionVenta;
	unidades: number;
	precio_mayor_id?: string | null;
}

/** Lo mínimo que manda el navegador para registrar una venta. */
export interface ItemVenta {
	producto_id: string;
	cantidad: number;
	presentacion: PresentacionVenta;
	/** Si viene, la venta usa el precio y las unidades de ese precio al mayor. */
	precio_mayor_id?: string | null;
}

/**
 * Lee y valida el JSON de items que llega del formulario.
 * Se usa en Ventas (fuente de verdad: el servidor).
 */
export function leerItemsVenta(texto: string): {
	items: ItemVenta[] | null;
	error: string | null;
} {
	let items: unknown;
	try {
		items = JSON.parse(texto);
	} catch {
		return { items: null, error: 'No se pudo leer el detalle de la venta.' };
	}

	if (!Array.isArray(items) || items.length === 0) {
		return { items: null, error: 'Agregá al menos un producto a la venta.' };
	}

	for (const item of items as Partial<ItemVenta>[]) {
		const presentacion = item?.presentacion ?? 'unidad';
		const precioMayorId = item?.precio_mayor_id ?? null;
		if (
			typeof item?.producto_id !== 'string' ||
			!item.producto_id ||
			!Number.isInteger(item?.cantidad) ||
			(item.cantidad ?? 0) <= 0 ||
			!esPresentacionVenta(presentacion)
		) {
			return {
				items: null,
				error: 'Hay un producto con una cantidad o presentación inválida. Revisá el carrito.'
			};
		}
		if (
			precioMayorId !== null &&
			(typeof precioMayorId !== 'string' || !/^[0-9a-f-]{36}$/i.test(precioMayorId))
		) {
			return { items: null, error: 'Hay un precio al mayor inválido. Revisá el carrito.' };
		}
		if (presentacion === 'bandeja' && precioMayorId === null) {
			return {
				items: null,
				error: 'La presentación bandeja solo se puede vender con un precio al mayor.'
			};
		}
		item.presentacion = presentacion;
		item.precio_mayor_id = precioMayorId;
	}

	return { items: items as ItemVenta[], error: null };
}

/** Factura lista para mostrar e imprimir (la arma el servidor). */
export interface Factura {
	numero: number;
	fecha: string;
	medio: string;
	/** Almacén desde el que se vendió (sede principal o puesto). */
	almacen?: string | null;
	/** Datos opcionales del cliente, guardados con la venta. */
	cliente_nombre?: string | null;
	cliente_cedula?: string | null;
	total: number;
	/** Tasa de ventas (COP por bolívar) guardada con la venta. Null si no había. */
	tasa_venta: number | null;
	/** Total de la factura en bolívares. Null si no había tasa o no aplica. */
	total_ves: number | null;
	/** Los comprobantes de fiado no son ventas: muestran la deuda pendiente. */
	esFiado?: boolean;
	saldo?: number;
	nota?: string | null;
	cajero: string | null;
	items: {
		nombre: string;
		cantidad: number;
		precio_unitario: number;
		presentacion: PresentacionVenta;
		unidades: number;
	}[];
}

export interface Venta {
	id: number;
	fecha: string;
	usuario_email: string | null;
	medio_pago: string;
	total: number;
	tasa_venta: number | null;
	total_ves: number | null;
	items: VentaItem[];
}

export interface ResumenVentas {
	total: number;
	cantidad: number;
	porMedio: Record<string, number>;
}

/** Desglose por medio de pago guardado en un cierre de caja. */
export interface DetalleCierre {
	medio_pago: string;
	cantidad: number;
	total: number;
}

/** Cierre de caja registrado (lo devuelve la función SQL `cerrar_caja`). */
export interface CierreCaja {
	id: number;
	fecha: string;
	usuario_email: string | null;
	desde: string | null;
	hasta: string;
	cantidad: number;
	total: number;
	/** Abonos de clientes cobrados en el período, sumados al total. */
	abonos?: number;
	/** Gastos en efectivo descontados del total. */
	gastos?: number;
	/** Equivalente en pesos de los bolívares recibidos, descontado del total. */
	conversiones?: number;
	/** Ventas + abonos - gastos - conversiones en efectivo. */
	neto?: number;
	detalle: DetalleCierre[];
}

/** Tipo de cierre automático: semanal (sábados) o mensual (fin de mes). */
export type TipoCierrePeriodo = 'semanal' | 'mensual';

/** Cierre semanal o mensual generado automáticamente por pg_cron. */
export interface CierrePeriodo {
	id: number;
	tipo: TipoCierrePeriodo;
	desde: string;
	hasta: string;
	cierres: number;
	ventas: number;
	total: number;
	abonos?: number;
	gastos?: number;
	conversiones?: number;
	neto?: number;
	detalle: DetalleCierre[];
	creado_en: string;
}

/** Fila que devuelve la función SQL `resumen_ventas`. */
export interface FilaResumen {
	medio_pago: string;
	cantidad: number | string;
	total: number | string;
}

export function resumirVentas(filas: FilaResumen[] | null): ResumenVentas {
	const porMedio: Record<string, number> = {};
	let total = 0;
	let cantidad = 0;

	for (const fila of filas ?? []) {
		const subtotal = Number(fila.total) || 0;
		porMedio[fila.medio_pago] = (porMedio[fila.medio_pago] ?? 0) + subtotal;
		total += subtotal;
		cantidad += Number(fila.cantidad) || 0;
	}

	return { total, cantidad, porMedio };
}
