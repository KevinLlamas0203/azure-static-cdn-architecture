'use strict';

/*
 * StreamMetrics - lógica del dashboard.
 * Regla de seguridad: los datos dinámicos se insertan SOLO con .textContent.
 * No se usa ninguna API que interprete cadenas como HTML.
 */

// Datos simulados (en producción vendrían de una API)
const usuario = 'analista.kevin';

const metricas = [
  { etiqueta: 'Usuarios activos', valor: 1284, unidad: '', tendencia: 4.2 },
  { etiqueta: 'Latencia p95', valor: 87, unidad: ' ms', tendencia: -2.1 },
  { etiqueta: 'Solicitudes / min', valor: 15320, unidad: '', tendencia: 7.8 },
  { etiqueta: 'Cache HIT ratio', valor: 93, unidad: ' %', tendencia: 1.4 }
];

const clientes = [
  { nombre: 'Agroexport MX', estado: 'OK' },
  { nombre: 'Retail Norte', estado: 'OK' },
  // Dato "malicioso" que llega desde el backend: debe verse como texto
  { nombre: '<img src=x onerror=alert("xss")>', estado: 'Revisar' },
  { nombre: 'LogiSur', estado: 'OK' }
];

// ---------- Utilidades ----------
const $ = (selector) => document.querySelector(selector);
const $$ = (selector) => document.querySelectorAll(selector);

function crearElemento(etiqueta, clase, texto) {
  const el = document.createElement(etiqueta);
  if (clase) el.className = clase;
  if (texto !== undefined) el.textContent = texto; // inserción segura
  return el;
}

const formato = new Intl.NumberFormat('es-MX');

// ---------- Render ----------
function renderTarjetas() {
  const contenedor = $('#tarjetas');
  metricas.forEach((m, i) => {
    const card = crearElemento('article', 'card');
    card.dataset.indice = String(i);
    card.append(
      crearElemento('span', 'card__label', m.etiqueta),
      crearElemento('span', 'card__value', ''),
      crearElemento('span', 'card__trend', '')
    );
    contenedor.append(card);
  });
  actualizarTarjetas();
}

function actualizarTarjetas() {
  $$('.card').forEach((card) => {
    const m = metricas[Number(card.dataset.indice)];
    card.querySelector('.card__value').textContent = formato.format(m.valor) + m.unidad;
    const trend = card.querySelector('.card__trend');
    const sube = m.tendencia >= 0;
    trend.textContent = (sube ? '▲ ' : '▼ ') + Math.abs(m.tendencia).toFixed(1) + ' %';
    trend.className = 'card__trend ' + (sube ? 'card__trend--up' : 'card__trend--down');
  });
  $('#ultima-actualizacion').textContent = new Date().toLocaleTimeString('es-MX');
}

function renderClientes() {
  const lista = $('#lista-clientes');
  clientes.forEach((c) => {
    const li = crearElemento('li');
    li.append(crearElemento('span', null, c.nombre), crearElemento('span', null, c.estado));
    lista.append(li);
  });
}

// Simulación de datos en tiempo real
function simularTiempoReal() {
  metricas.forEach((m) => {
    const variacion = 1 + (Math.random() - 0.5) * 0.04;
    m.valor = Math.max(0, Math.round(m.valor * variacion));
    m.tendencia = Number(((Math.random() - 0.4) * 10).toFixed(1));
  });
  actualizarTarjetas();
}

// ---------- Imagen del contenedor privado ----------
function vigilarImagen() {
  const img = $('#img-topologia');
  const estado = $('#estado-imagen');
  const ok = () => { estado.textContent = 'Imagen entregada por Azure Front Door desde el contenedor privado (origen autenticado).'; };
  const error = () => { estado.textContent = 'No se pudo cargar la imagen: el contenedor es privado y la ruta no está autorizada.'; };
  if (img.complete) {
    img.naturalWidth > 0 ? ok() : error();
  } else {
    img.addEventListener('load', ok, { once: true });
    img.addEventListener('error', error, { once: true });
  }
}

// ---------- Prueba XSS ----------
function inyectar(texto) {
  const salida = $('#salida-xss');
  salida.textContent = texto; // el navegador lo trata como nodo de texto, nunca como HTML
  $('#nodos-xss').textContent = String(salida.children.length);
  console.info('[XSS-TEST] Cadena inyectada:', texto);
  console.info('[XSS-TEST] Elementos HTML creados en el destino:', salida.children.length);
}

function iniciar() {
  $('#usuario-actual').textContent = usuario;
  $('#anio').textContent = '© ' + new Date().getFullYear();
  renderTarjetas();
  renderClientes();
  vigilarImagen();

  const form = $('#form-xss');
  form.addEventListener('submit', (e) => {
    e.preventDefault();
    inyectar($('#entrada-xss').value);
  });
  inyectar($('#entrada-xss').value);

  setInterval(simularTiempoReal, 3000);
}

document.addEventListener('DOMContentLoaded', iniciar);
