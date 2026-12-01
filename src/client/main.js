import { ROLES } from './catalogos.js';
import { api, esc } from './util.js';
import { AVISO_BORRADOR, AVISO_INTEGRAL, AVISO_PERSONAL, AVISO_VERSION, RUTA_AVISO, avisoHTML } from './aviso.js';
import * as pc from './pc.js';
import * as ipad from './ipad.js';

const root = document.getElementById('app');

export const state = {
  perfil: null,
  modal: null,
  toast: null,
  modo: leerModo(), // 'tablero' o 'captura' para quien puede usar las dos pantallas
};

// Front Desk y Administración usan su misma cuenta para el tablero y para la captura de
// documentos. Las cuentas de estación (área iPad) solo abren la captura.
const CAPTURAN = ['frontdesk', 'admin'];
export const puedeCapturar = () => CAPTURAN.includes(state.perfil?.rol);
export const enCaptura = () => !!state.perfil && (state.perfil.rol === 'ipad' || (puedeCapturar() && state.modo === 'captura'));

// La pantalla elegida se recuerda solo en esta pestaña, para que al recargar no se pierda.
function leerModo() {
  try {
    const m = sessionStorage.getItem('tz-modo');
    return m === 'tablero' || m === 'captura' ? m : null;
  } catch {
    return null;
  }
}
function guardarModo(m) {
  state.modo = m;
  try {
    if (m) sessionStorage.setItem('tz-modo', m);
    else sessionStorage.removeItem('tz-modo');
  } catch {
    /* sin almacenamiento: se vuelve a preguntar al recargar */
  }
}

// Cambia entre el tablero y la captura sin cerrar sesión. Con un código, la captura
// se abre directo con ese huésped (sin escanear).
export function irA(modo, codigo) {
  if (!puedeCapturar()) return;
  ipad.detener();
  guardarModo(modo);
  // Se conserva la dirección del tablero: al volver, se regresa a la misma pantalla.
  if (modo === 'captura') {
    state.modal = null;
    document.querySelector('.scrim')?.remove();
  }
  render({ codigo });
}

const ICONO = '<img class="brand-logo" src="/logo-fairmont.png" width="24" height="24" alt="" aria-hidden="true">';

// Aviso de derechos de autor al pie de las pantallas de PC.
export const PIE = () => `<footer class="pie">© ${new Date().getFullYear()} Cristian Lázaro. Todos los derechos reservados.</footer>`;

// ------------------------------------------------------------------ avisos
let toastT;
export function toast(msg) {
  state.toast = msg;
  clearTimeout(toastT);
  pintarToast();
  toastT = setTimeout(() => {
    state.toast = null;
    pintarToast();
  }, 3600);
}
function pintarToast() {
  document.querySelector('.toast')?.remove();
  if (state.toast) {
    const el = document.createElement('div');
    el.className = 'toast';
    el.setAttribute('role', 'status');
    el.textContent = state.toast;
    document.body.appendChild(el);
  }
}

// ------------------------------------------------------------------ inicio de sesión
function loginHTML(error) {
  return `<main class="login"><form class="card" data-form="login" novalidate>
    <div class="brand">${ICONO}Taxzero<small>Expedientes tax free</small></div>
    <div><h1>Inicia <span class="hl">sesión</span></h1><p class="muted mt-8">Usa el usuario de tu área. Cada área ve solo su módulo.</p></div>
    <div class="field"><label for="l-email">Correo</label><input type="email" id="l-email" autocomplete="username" required></div>
    <div class="field"><label for="l-clave">Contraseña</label><input type="password" id="l-clave" autocomplete="current-password" required></div>
    <p class="err" id="l-err" ${error ? '' : 'hidden'}>${esc(error || '')}</p>
    <button type="submit" class="btn primary block">Entrar</button>
    <p class="muted center small"><a href="${RUTA_AVISO}">Aviso de privacidad</a></p>
  </form>${PIE()}</main>`;
}

function mostrarLogin(error) {
  state.perfil = null;
  document.body.classList.remove('ipad-mode');
  ipad.detener();
  root.innerHTML = loginHTML(error);
  document.getElementById('l-email')?.focus();
}

async function entrar(form) {
  const email = form.querySelector('#l-email').value.trim();
  const clave = form.querySelector('#l-clave').value;
  const err = form.querySelector('#l-err');
  const btn = form.querySelector('button[type=submit]');
  if (!email || !clave) {
    err.hidden = false;
    err.textContent = 'Escribe tu correo y contraseña.';
    return;
  }
  btn.disabled = true;
  btn.textContent = 'Entrando…';
  try {
    const { perfil } = await api('POST', '/api/sesion', { email, clave }, { onUnauthorized: false });
    state.perfil = perfil;
    guardarModo(null);
    if (location.hash && perfil.rol === 'ipad') location.hash = '';
    render();
  } catch (e) {
    err.hidden = false;
    err.textContent = e.message;
    btn.disabled = false;
    btn.textContent = 'Entrar';
  }
}

export async function salir() {
  ipad.detener();
  guardarModo(null);
  await api('DELETE', '/api/sesion').catch(() => undefined);
  location.hash = '';
  mostrarLogin();
}

// ------------------------------------------------------------------ aviso de privacidad
const borradorHTML = () =>
  AVISO_BORRADOR ? '<p class="notice"><b>Borrador pendiente de validación del área legal.</b></p>' : '';

export function avisoIntegralHTML() {
  return ['es', 'en'].map((l) => {
    const A = AVISO_INTEGRAL[l];
    return `<section class="aviso" lang="${l}"><h2>${esc(A.titulo)}</h2>${A.secciones.map(([t, p]) => `<h3>${esc(t)}</h3><p>${avisoHTML(p, esc)}</p>`).join('')}</section>`;
  }).join('');
}

// Página pública del aviso (no requiere sesión). El huésped la puede abrir en su teléfono.
function mostrarAvisoPublico() {
  document.body.classList.remove('ipad-mode');
  root.innerHTML = `<main class="wrap aviso-pag"><div class="card flat stack">
    <div class="brand">${ICONO}Taxzero<small>Fairmont Mayakoba</small></div>
    ${borradorHTML()}${avisoIntegralHTML()}
    <p class="muted small">Versión ${esc(AVISO_VERSION)}</p>
    <p><a href="#/">${state.perfil ? 'Volver a Taxzero' : 'Ir al inicio de sesión'}</a></p>
  </div>${PIE()}</main>`;
}

function mostrarAvisoPersonal(error) {
  document.body.classList.remove('ipad-mode');
  root.innerHTML = `<main class="login"><form class="card aviso-card" data-form="aviso" novalidate>
    <div class="brand">${ICONO}Taxzero<small>Expedientes tax free</small></div>
    <div><h1>${esc(AVISO_PERSONAL.titulo)}</h1><p class="muted mt-8">Hola, ${esc(state.perfil.nombre)}. Antes de entrar, lee y acepta lo siguiente. Solo se pide una vez, o cuando el aviso cambie.</p></div>
    ${borradorHTML()}
    <ul class="aviso-lista">${AVISO_PERSONAL.puntos.map((x) => `<li>${esc(x)}</li>`).join('')}</ul>
    <p class="small"><a href="${RUTA_AVISO}" target="_blank" rel="noopener">Leer el aviso de privacidad para huéspedes</a></p>
    <label class="check-inline"><input type="checkbox" id="av-ok"> He leído el aviso y me comprometo a cumplirlo.</label>
    <p class="err" id="av-err" ${error ? '' : 'hidden'}>${esc(error || '')}</p>
    <div class="row space-between"><button type="button" class="btn" data-a="salir">Cerrar sesión</button><button type="submit" class="btn primary" id="av-btn" disabled>Aceptar y entrar</button></div>
  </form></main>`;
}

async function aceptarAviso(form) {
  const btn = form.querySelector('#av-btn');
  btn.disabled = true;
  btn.textContent = 'Guardando…';
  try {
    const { perfil } = await api('POST', '/api/aviso', { version: AVISO_VERSION });
    state.perfil = perfil;
    render();
  } catch (e) {
    mostrarAvisoPersonal(e.message);
  }
}

// ------------------------------------------------------------------ elegir pantalla
function mostrarEleccion() {
  document.body.classList.remove('ipad-mode');
  ipad.detener();
  const p = state.perfil;
  root.innerHTML = `<main class="login"><div class="card elegir">
    <div class="brand">${ICONO}Taxzero<small>Expedientes tax free</small></div>
    <div><h1>¿A dónde quieres <span class="hl">entrar</span>?</h1><p class="muted mt-8">Hola, ${esc(p.nombre)}. Puedes cambiar de pantalla en cualquier momento sin cerrar sesión.</p></div>
    <div class="elegir-op">
      <button type="button" class="op" data-a="ir-tablero"><span class="op-ic" aria-hidden="true"><svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><rect x="3" y="4" width="18" height="14" rx="2"/><path d="M8 21h8M7 9h6M7 13h10"/></svg></span>
        <b>Tablero</b><span class="muted">Grupos, huéspedes, códigos QR y expedientes.</span></button>
      <button type="button" class="op" data-a="ir-captura"><span class="op-ic" aria-hidden="true"><svg width="26" height="26" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/></svg></span>
        <b>Captura de documentos</b><span class="muted">Escanear el QR del huésped y tomar las fotos.</span></button>
    </div>
    <p class="center small"><button type="button" class="linkbtn" data-a="salir">Cerrar sesión</button></p>
  </div>${PIE()}</main>`;
}

// ------------------------------------------------------------------ marco
function secciones(rol) {
  const s = [['/', 'Grupos']];
  if (rol === 'admin' || rol === 'impuestos') s.push(['/bitacora', 'Bitácora']);
  if (rol === 'admin') s.push(['/usuarios', 'Usuarios']);
  return s;
}
function seccionActual() {
  const h = location.hash.replace(/^#/, '');
  return ['/bitacora', '/usuarios'].find((x) => h.startsWith(x)) || '/';
}
export function header() {
  const p = state.perfil;
  const r = ROLES[p.rol];
  const ini = p.nombre.split(/\s+/).map((x) => x[0]).slice(0, 2).join('').toUpperCase();
  return `<header class="top"><div class="wrap top-in">
    <a class="brand" href="#/">${ICONO}Taxzero<small>Expedientes tax free</small></a>
    <nav class="roles" aria-label="Secciones">${secciones(p.rol).map(([h, t]) => `<a class="tab" href="#${h}" aria-selected="${seccionActual() === h}">${t}</a>`).join('')}${puedeCapturar() ? '<button type="button" class="tab tab-captura" data-a="ir-captura">Ir a captura</button>' : ''}</nav>
    <div class="who"><span class="avatar">${esc(ini)}</span><span>${esc(p.nombre)}<br><small>${esc(r.label)} · ${r.where} · <button class="linkbtn" data-a="miclave">Cambiar contraseña</button> · <button class="linkbtn" data-a="salir">Cerrar sesión</button></small></span></div>
    <details class="who-m"><summary aria-label="Mi cuenta"><span class="avatar">${esc(ini)}</span><span class="who-m-t">Mi cuenta</span></summary>
      <div class="who-m-panel"><p><b>${esc(p.nombre)}</b><br><span class="muted">${esc(r.label)} · ${r.where}</span></p>
        <button class="btn block" data-a="miclave">Cambiar contraseña</button><button class="btn block" data-a="salir">Cerrar sesión</button></div></details>
  </div></header>`;
}

export function render(opc = {}) {
  if (location.hash === RUTA_AVISO) return mostrarAvisoPublico();
  if (!state.perfil) return mostrarLogin();
  if (state.perfil.aviso_version !== AVISO_VERSION) {
    ipad.detener();
    return mostrarAvisoPersonal();
  }
  if (puedeCapturar() && !state.modo) return mostrarEleccion();
  if (enCaptura()) {
    document.body.classList.add('ipad-mode');
    return ipad.montar(root, opc.codigo);
  }
  document.body.classList.remove('ipad-mode');
  pc.montar(root);
}

// ------------------------------------------------------------------ eventos globales
document.addEventListener('submit', (ev) => {
  const f = ev.target.closest('[data-form="login"]');
  if (f) {
    ev.preventDefault();
    entrar(f);
  }
  const a = ev.target.closest('[data-form="aviso"]');
  if (a) {
    ev.preventDefault();
    if (a.querySelector('#av-ok').checked) aceptarAviso(a);
  }
});
document.addEventListener('change', (ev) => {
  if (ev.target.id === 'av-ok') document.getElementById('av-btn').disabled = !ev.target.checked;
});
document.addEventListener('click', (ev) => {
  const el = ev.target.closest('[data-a="salir"]');
  if (el) salir();
  const ir = ev.target.closest('[data-a="ir-tablero"],[data-a="ir-captura"]');
  if (ir && !ir.disabled) irA(ir.dataset.a === 'ir-captura' ? 'captura' : 'tablero');
  // El menú de cuenta del teléfono se cierra al elegir una opción o al tocar fuera de él.
  const menu = document.querySelector('details.who-m[open]');
  if (menu && (!menu.contains(ev.target) || ev.target.closest('.who-m-panel button'))) menu.open = false;
});
window.addEventListener('tz:sesion-terminada', () => {
  if (state.perfil) mostrarLogin('Tu sesión terminó. Vuelve a iniciar sesión.');
});
window.addEventListener('tz:aviso-pendiente', () => {
  if (state.perfil) {
    state.perfil.aviso_version = null;
    render();
  }
});
let enAviso = location.hash === RUTA_AVISO;
window.addEventListener('hashchange', () => {
  const aviso = location.hash === RUTA_AVISO;
  if (aviso || enAviso || !state.perfil || state.perfil.aviso_version !== AVISO_VERSION) {
    enAviso = aviso;
    return render();
  }
  if (puedeCapturar() && !state.modo) return;
  if (!enCaptura()) pc.montar(root);
});

// ------------------------------------------------------------------ arranque
(async () => {
  if (location.hash === RUTA_AVISO) mostrarAvisoPublico();
  else root.innerHTML = '<div class="loading"><span class="spinner"></span>Cargando…</div>';
  try {
    const { perfil } = await api('GET', '/api/sesion', undefined, { onUnauthorized: false });
    state.perfil = perfil;
    render();
  } catch {
    if (location.hash === RUTA_AVISO) mostrarAvisoPublico();
    else mostrarLogin();
  }
})();
