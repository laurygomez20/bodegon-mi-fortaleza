import type { SupabaseClient } from '@supabase/supabase-js';
import { esUuid } from './almacenes.ts';
import type { PresentacionVenta } from './ventas.ts';

/** Identificador del medio de pago que representa un fiado (nunca una venta). */
export const MEDIO_CREDITO = 'credito';

export interface Cliente {
	id: string;
	nombre: string;
	cedula: string | null;
	/** NULL = sin límite. */
	limite_credito: number | null;
	activo: boolean;
	creado_en: string;
	actualizado_en?: string;
}

export interface ClienteResumen extends Cliente {
	/** Suma de los saldos pendientes de sus fiados. */
	deuda: number;
}

export interface FiadoItem {
	fiado_id?: number;
	producto_id: string | null;
	nombre: string;
	cantidad: number;
	precio_unitario: number;
	presentacion: PresentacionVenta;
	unidades: number;
	precio_mayor_id?: string | null;
}

export interface Fiado {
	id: number;
	fecha: string;
	cliente_id: string;
	cliente_nombre?: string | null;
	cliente_cedula?: string | null;
	usuario_id: string | null;
	usuario_email: string | null;
	almacen_id: string | null;
	almacen_nombre?: string | null;
	total: number;
	saldo: number;
	nota: string;
	items: FiadoItem[];
}

export interface Abono {
	id: number;
	fecha: string;
	cliente_id: string;
	cliente_nombre?: string | null;
	cliente_cedula?: string | null;
	usuario_email: string | null;
	monto: number;
	medio_pago: string;
	nota: string;
	cierre_id: number | null;
}

function numero(valor: unknown): number {
	const n = Number(valor);
	return Number.isFinite(n) ? n : 0;
}

function normalizarCliente(fila: Cliente): Cliente {
	const limite =
		fila.limite_credito === null || fila.limite_credito === undefined
			? null
			: numero(fila.limite_credito);
	return {
		...fila,
		nombre: String(fila.nombre ?? '').trim(),
		cedula: fila.cedula ? String(fila.cedula).trim() : null,
		limite_credito: limite !== null && limite >= 0 ? limite : null,
		activo: fila.activo !== false
	};
}

function normalizarFiado(fila: Fiado): Fiado {
	const total = Math.max(0, numero(fila.total));
	return {
		...fila,
		total,
		saldo: Math.min(total, Math.max(0, numero(fila.saldo))),
		nota: String(fila.nota ?? ''),
		items: Array.isArray(fila.items) ? fila.items : []
	};
}

function normalizarAbono(fila: Abono): Abono {
	return {
		...fila,
		monto: Math.max(0, numero(fila.monto)),
		nota: String(fila.nota ?? '')
	};
}

/** Clientes ordenados por nombre. Si falta la migración, devuelve una lista vacía. */
export async function listarClientes(cliente: SupabaseClient): Promise<Cliente[]> {
	const { data, error } = await cliente
		.from('clientes')
		.select('id, nombre, cedula, limite_credito, activo, creado_en, actualizado_en')
		.order('nombre')
		.returns<Cliente[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarCliente);
}

/** Fiados con su detalle. Los nombres se completan aparte para no depender de joins. */
export async function listarFiados(cliente: SupabaseClient, limite = 200): Promise<Fiado[]> {
	const { data, error } = await cliente
		.from('fiados')
		.select('id, fecha, cliente_id, usuario_id, usuario_email, almacen_id, total, saldo, nota')
		.order('fecha', { ascending: false })
		.limit(limite)
		.returns<Omit<Fiado, 'items'>[]>();
	if (error) throw new Error(error.message);

	const ids = (data ?? []).map((fila) => fila.id);
	let items: FiadoItem[] = [];
	if (ids.length > 0) {
		const { data: detalle, error: errorDetalle } = await cliente
			.from('fiado_items')
			.select(
				'fiado_id, producto_id, nombre, cantidad, precio_unitario, presentacion, unidades, precio_mayor_id'
			)
			.in('fiado_id', ids)
			.order('id')
			.returns<FiadoItem[]>();
		if (errorDetalle) throw new Error(errorDetalle.message);
		items = detalle ?? [];
	}

	return (data ?? []).map((fila) =>
		normalizarFiado({
			...fila,
			items: items.filter((item) => item.fiado_id === fila.id)
		})
	);
}

/** Abonos registrados, de los más nuevos a los más viejos. */
export async function listarAbonos(cliente: SupabaseClient, limite = 200): Promise<Abono[]> {
	const { data, error } = await cliente
		.from('abonos_cliente')
		.select('id, fecha, cliente_id, usuario_email, monto, medio_pago, nota, cierre_id')
		.order('fecha', { ascending: false })
		.limit(limite)
		.returns<Abono[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarAbono);
}

/** Abonos que todavía no entraron en un cierre de caja. */
export async function listarAbonosAbiertos(cliente: SupabaseClient): Promise<Abono[]> {
	const { data, error } = await cliente
		.from('abonos_cliente')
		.select('id, fecha, cliente_id, usuario_email, monto, medio_pago, nota, cierre_id')
		.is('cierre_id', null)
		.order('fecha')
		.returns<Abono[]>();
	if (error) throw new Error(error.message);
	return (data ?? []).map(normalizarAbono);
}

/** Agrega a cada cliente la deuda que surge de los saldos de sus fiados. */
export function clientesConDeuda(clientes: Cliente[], fiados: Fiado[]): ClienteResumen[] {
	return clientes.map((cliente) => ({
		...cliente,
		deuda: fiados
			.filter((fiado) => fiado.cliente_id === cliente.id)
			.reduce((suma, fiado) => suma + fiado.saldo, 0)
	}));
}

/** Completa nombres y cédulas para mostrar sin depender de relaciones anidadas. */
export function completarNombres<T extends { cliente_id: string }>(
	filas: T[],
	clientes: Cliente[]
): (T & { cliente_nombre: string | null; cliente_cedula: string | null })[] {
	const porId = new Map(clientes.map((cliente) => [cliente.id, cliente]));
	return filas.map((fila) => {
		const cliente = porId.get(fila.cliente_id);
		return {
			...fila,
			cliente_nombre: cliente?.nombre ?? null,
			cliente_cedula: cliente?.cedula ?? null
		};
	});
}

/** Valida el clientes_id que viene del formulario. */
export function clienteValido(valor: string): boolean {
	return esUuid(valor.trim());
}
