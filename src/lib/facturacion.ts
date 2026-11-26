import type { SupabaseClient } from '@supabase/supabase-js';
import type { Factura, VentaItem } from '#lib/ventas.ts';

/**
 * Arma el comprobante leyendo la venta ya guardada.
 *
 * Se vuelve a consultar la base después de `registrar_venta` para que lo
 * impreso coincida exactamente con lo que quedó registrado, no con el carrito
 * del navegador.
 */
export async function facturaDeVenta(
	supabase: SupabaseClient,
	ventaId: number,
	medio: string,
	almacenId: string,
	usuarioEmail: string | null
): Promise<Factura> {
	const [{ data: venta }, { data: detalle }, { data: almacen }] = await Promise.all([
		supabase
			.from('ventas')
			.select(
				'id, fecha, medio_pago, total, usuario_email, cliente_nombre, cliente_cedula, tasa_venta, total_ves'
			)
			.eq('id', ventaId)
			.maybeSingle(),
		supabase
			.from('venta_items')
			.select('nombre, cantidad, precio_unitario, presentacion, unidades')
			.eq('venta_id', ventaId)
			.order('id'),
		supabase.from('almacenes').select('nombre').eq('id', almacenId).maybeSingle()
	]);

	const filas = (detalle ?? []) as Pick<
		VentaItem,
		'nombre' | 'cantidad' | 'precio_unitario' | 'presentacion' | 'unidades'
	>[];

	return {
		numero: venta?.id ?? ventaId,
		fecha: venta?.fecha ?? new Date().toISOString(),
		medio: venta?.medio_pago ?? medio,
		almacen: almacen?.nombre ?? null,
		cliente_nombre: venta?.cliente_nombre ?? null,
		cliente_cedula: venta?.cliente_cedula ?? null,
		total: Number(venta?.total) || 0,
		tasa_venta: Number(venta?.tasa_venta) > 0 ? Number(venta?.tasa_venta) : null,
		total_ves: Number(venta?.total_ves) > 0 ? Number(venta?.total_ves) : null,
		cajero: venta?.usuario_email ?? usuarioEmail,
		items: filas.map((fila) => ({
			nombre: fila.nombre,
			cantidad: Number(fila.cantidad),
			precio_unitario: Number(fila.precio_unitario),
			presentacion: fila.presentacion ?? 'unidad',
			unidades: Number(fila.unidades) || 1
		}))
	};
}

/**
 * Comprobante de un fiado ya guardado. Reutiliza el mismo diseño del recibo de
 * venta, pero deja claro que no es una venta y muestra el saldo pendiente.
 */
export async function facturaDeFiado(
	supabase: SupabaseClient,
	fiadoId: number,
	usuarioEmail: string | null
): Promise<Factura> {
	const [{ data: fiado }, { data: detalle }] = await Promise.all([
		supabase
			.from('fiados')
			.select('id, fecha, cliente_id, usuario_email, almacen_id, total, saldo, nota')
			.eq('id', fiadoId)
			.maybeSingle(),
		supabase
			.from('fiado_items')
			.select('nombre, cantidad, precio_unitario, presentacion, unidades')
			.eq('fiado_id', fiadoId)
			.order('id')
	]);

	const [{ data: cliente }, { data: almacen }] = await Promise.all([
		supabase
			.from('clientes')
			.select('nombre, cedula')
			.eq('id', fiado?.cliente_id ?? '00000000-0000-0000-0000-000000000000')
			.maybeSingle(),
		supabase
			.from('almacenes')
			.select('nombre')
			.eq('id', fiado?.almacen_id ?? '00000000-0000-0000-0000-000000000000')
			.maybeSingle()
	]);

	const filas = (detalle ?? []) as Pick<
		VentaItem,
		'nombre' | 'cantidad' | 'precio_unitario' | 'presentacion' | 'unidades'
	>[];

	return {
		numero: fiado?.id ?? fiadoId,
		fecha: fiado?.fecha ?? new Date().toISOString(),
		medio: 'credito',
		almacen: almacen?.nombre ?? null,
		cliente_nombre: cliente?.nombre ?? null,
		cliente_cedula: cliente?.cedula ?? null,
		total: Number(fiado?.total) || 0,
		tasa_venta: null,
		total_ves: null,
		esFiado: true,
		saldo: Number(fiado?.saldo) || 0,
		nota: fiado?.nota ?? null,
		cajero: fiado?.usuario_email ?? usuarioEmail,
		items: filas.map((fila) => ({
			nombre: fila.nombre,
			cantidad: Number(fila.cantidad),
			precio_unitario: Number(fila.precio_unitario),
			presentacion: fila.presentacion ?? 'unidad',
			unidades: Number(fila.unidades) || 1
		}))
	};
}
