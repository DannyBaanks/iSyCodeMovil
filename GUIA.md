# GUIA — Link Desktop real (iPhone ↔ OpenCode)

> Guía humana para operar el flujo real de emparejamiento. Todo comando aquí
> fue ejecutado y su salida es la real capturada en esta máquina (2026-09-18,
> opencode 1.18.31, Windows). Si un comando no se pudo probar, se marca.

---

## El comando que viniste a buscar

En la carpeta del proyecto que quieres que OpenCode controle:

```bash
npx --yes github:DannyBaanks/iSyCodeMovil#main link
```

Eso es todo en el escritorio. El resto es pegar el link en el iPhone.

---

## La regla de oro

**La terminal que lanzó `link` debe permanecer abierta.** El password es
efímero: al cerrar esa terminal muere el servidor y el password queda
inválido. Y jamás hagas port-forward del puerto 4096 a internet — este
flujo es para una LAN de confianza (o túnel TLS/VPN).

---

## Paso 1 — Lanzar el link (escritorio)

Salida real capturada (el password mostrado era de una sesión ya cerrada;
cada corrida genera uno nuevo):

```

iyscode native / desktop link
────────────────────────────────────────
project   C:\Development\ISyCo Git\IysCodeMovil
server    http://192.168.1.102:4096

paste this into the iPhone app:

iyscodemovil://pair?host=192.168.1.102&port=4096&username=iyscode&password=%3CREDACTED%3E&directory=C%3A%5CDevelopment%5CISyCo+Git%5CIysCodeMovil

Keep this terminal open. Ctrl+C stops the link.
────────────────────────────────────────

opencode server listening on http://0.0.0.0:4096
```

El password del pairing está oculto en este ejemplo. El Bridge genera uno
nuevo en cada ejecución y avisa que HTTP no cifra credenciales ni tráfico.

Si el Bridge no encuentra una IPv4 privada enrutable (RFC1918) imprime un
`WARNING` — significa que la IP impresa probablemente no la alcanza el
iPhone (p.ej. adaptadores Bluetooth/Hyper-V en `169.254.*`). Conecta ambos
equipos al mismo Wi-Fi y reintenta.

## Paso 2 — Conectar el iPhone

1. Instala la app (artefacto `IysCodeMovil-unsigned` del CI, firmado con
   iloader o vía sideload).
2. Pega el link `iyscodemovil://pair?...` en la primera pantalla y toca
   **connect**.
3. Si todo va bien verás `OpenCode connected` y la sesión del servidor.

## Paso 3 — Verificar (opcional, escritorio)

```powershell
# Salud del servidor con Basic auth (usa el password impreso en tu terminal):
Invoke-RestMethod "http://192.168.1.102:4096/global/health" `
  -Headers @{ Authorization = "Basic " + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("opencode:<PASSWORD>")) }
# Salida real: {"healthy":true,"version":"1.18.31"}

# Sin credencial el servidor responde 401 (protegido, como debe ser):
Invoke-RestMethod "http://192.168.1.102:4096/global/health"   # -> 401
```

---

## Cómo leer los estados

| Lo que ves | Significado | Qué hacer |
|---|---|---|
| `OpenCode connected` en la app | SSE + HTTP OK | A usar |
| `connection refused` / timeout en connect | Firewall bloquea inbound o el servidor no corre | Ver trampa #1 |
| `error: HTTP 401` en la app | Password/host mal pegados | Re-copia el link completo |
| `WARNING: no private-routable IPv4` en la terminal | La IP del pairing no es alcanzable por LAN | Mismo Wi-Fi, reintenta |
| `failed to start opencode` | `opencode` no está en PATH | Instala OpenCode (`npm i -g opencode-ai`) |
| Banner `Connection lost` en la app | Se cayó el SSE | Toca **Reconnect** (o cierra y relanza el link) |

---

## Las trampas (cada una costó tiempo real)

### 1. Firewall en red **Public** — el iPhone no conecta aunque todo lo demás esté bien

En esta máquina el Wi-Fi está con perfil **Public** (`Get-NetConnectionProfile`
→ `NetworkCategory: Public`); Windows bloquea inbound por defecto. Dos salidas:

- **GUI:** Configuración → Red e Internet → Wi-Fi → propiedades de la red →
  "Perfil de red" → **Privada** (acción del usuario, sin admin extra).
- O crea una regla inbound para el puerto 4096 en redes Privadas (requiere
  PowerShell como admin):

```powershell
# NO PROBADO (requiere admin): se deja documentado, no ejecutado
New-NetFirewallRule -DisplayName "OpencodeNative link" -Direction Inbound `
  -LocalPort 4096 -Protocol TCP -Action Allow -Profile Private
```

### 2. La IP del pairing puede no ser la del Wi-Fi

`os.networkInterfaces()` devuelve las interfaces en orden arbitrario; esta
máquina tiene 4 adaptadores en `169.254.*` (Bluetooth, Wi-Fi extra, Ethernet)
**antes** del Wi-Fi real `192.168.1.102`. El Bridge ahora elige una IPv4
privada (RFC1918) y avisa si no la encuentra. Si ves el `WARNING`, revisa qué
red tiene el iPhone.

### 3. `--directory` con espacios por línea de comandos

`node Bridge/bin/iyscodemovil.mjs link --directory "C:\ruta con espacios"`
funciona en una shell normal, pero lanzarlo vía `Start-Process -ArgumentList`
partió el argumento (`unknown option: Git\OpencodeNative` — capturado real).
Si usas wrappers que parten argumentos, **no pases `--directory`**: el Bridge
usa el directorio actual por defecto.

### 4. El servidor corre en el cwd, no donde lances npx

`npx ... link` expone **el directorio donde lo ejecutas**. Ejecútalo desde el
proyecto que quieres controlar (la `x-opencode-directory` del cliente viaja
desde el link, y el worktree del servidor queda fijado ahí).

### 5. El aviso de Node 20 deprecado en el arranque

El runner de acciones imprime "Node.js 20 is deprecated..." — es ruido de
`actions/checkout@v4`, no del flujo; ignóralo.

---

## Grok en tu computadora (experimental)

NO PROBADO de punta a punta en el iPhone: esta máquina no tiene Xcode, y el
enlace de Tailscale no se dejó abierto. El IPA que ya está en Descargas se
compiló antes de este adaptador, así que ese build no sabe abrir `grok://`.

El comando de GitHub (`npx ... #main`) todavía no trae este adaptador. En este
checkout, desde la carpeta del proyecto:

```bash
node Bridge/bin/iyscodemovil.mjs link --runtime grok --host tailscale --directory "$PWD"
```

Pega en el iPhone la línea `grok://pair?...`. El iPhone no habla con el
`localhost` del teléfono: entra por la IP de Tailscale. Grok escucha solo en
`127.0.0.1` de la computadora. El enlace lleva un token de la app. La clave
interna de Grok no sale de la computadora. No reenvíes el enlace.

Ctrl+C cierra el puente y Grok. Para volver a entrar hace falta un enlace
nuevo. No uses `--always-approve`.

Lo que sí se probó aquí, el 2026-10-09: `grok agent serve` en loopback responde
ACP (`initialize`, `session/new`, `session/list`). El proxy del Bridge en
`127.0.0.1` rechaza un WebSocket sin token. Con el token, el mismo proxy
reenvió un turno de texto y Grok contestó `pong` (`stopReason` end_turn, sin
herramientas). `session/list` devuelve una ventana global; la app se queda
solo con la carpeta emparejada. El historial no se carga. Archivos, terminal,
renombrar y borrar no están en este adaptador.

---

## Qué es real y qué no

- El servidor es **el OpenCode real** (1.18.31 probado): modelos, tools,
  permisos, diff, persistencia de sesiones ocurren en tu computadora.
- El iPhone renderiza el workbench nativo y habla HTTP/SSE con el servidor:
  `/session`, `/prompt_async` (204), `/abort`, `/file?path=` (el query es
  **obligatorio**), `/session/:id/shell` (el campo **agent** es
  **obligatorio**), `/provider`, `/config`, `/event` (SSE) — todos
  verificados contra el servidor real el 2026-09-18.
- La terminal/PTY del OpenCode TUI **no** corre en iOS (límite de la
  plataforma, documentado en `docs/IOS_LIMITATIONS.md`); no hay imitación.

## Inspección de controles con UI Doctor

```bash
python3 scripts/ui-doctor.py
```

El inspector lee el código Swift o una captura de accesibilidad guardada. Puedes usarlo con el teléfono desconectado. El inventario comienza con esta descripción:

```json
{"evidence": "estático: declaraciones de identificadores literales y plantillas"}
```

Cada entrada incluye el identificador, el archivo y la línea. Una misma vista puede tener varios identificadores o aparecer solo en una previsualización. Los candidatos a botón vacío requieren inspeccionar el código y su contexto.

Para revisar una captura XML de WebDriverAgent, usa `python3 scripts/ui-doctor.py --snapshot pantalla.xml --expect chat-open-sidebar`. El archivo debe contener el elemento Application y su geometría. Usa un identificador que deba estar visible en esa pantalla. Una captura del teclado permite detectar controles completamente cubiertos. El informe incluye la huella del XML y los hallazgos. El código de salida 0 indica que las reglas ejecutadas no encontraron incidencias, 1 indica hallazgos y 2 indica que el archivo o los argumentos impidieron la inspección. Una sola captura no permite comprobar navegación, envío, movimiento ni recibos.

## ISyCode IDE · Conectar mi PC

La app puede ser otra ventana de ISyCode IDE: las mismas conversaciones, permisos y Git. Hace falta Tailscale en el iPhone y en la PC, con la misma cuenta.

1. En la PC, con el IDE abierto, escribe `/movil` para llevar esa conversación, o `/movil todo` para llevar todo el IDE.
2. En el iPhone abre **Tus computadoras → Conectar mi PC** y pon los seis números, o toca **Escanear el QR**. La primera vez también pide la dirección de la PC; el QR ya la trae.
3. Listo. El iPhone queda guardado y la próxima vez entra solo. Para quitarlo usa **Quitar** en la ventana de `/movil`, o **Olvidar esta computadora** aquí.

| En la app | Qué hace |
| --- | --- |
| Chat | Muestra la respuesta mientras se escribe. Puedes agregar algo mientras el agente trabaja: queda **En espera** hasta su siguiente paso |
| Permisos | Muestra el comando o el cambio completo. **Permitir una vez** vale solo para esa pregunta. Lo que no cabe completo se aprueba en la PC |
| Barra lateral | Las conversaciones de todas las carpetas, cuáles trabajan y cuáles esperan tu permiso |
| Git (menú ··· del chat) | Cambios, revisar, commit, subir, ramas, historial y PR con sus pruebas |
| Archivos | Los del proyecto, solo para leer. Los de claves no se abren |
| + | Fotos y archivos del iPhone: hasta 4 por mensaje y 8 MB entre todos |

Los avisos llegan con la app abierta. Con la app cerrada, el iPhone no se entera de que el agente pregunta algo hasta que la abres.

### Prueba entre repositorios

Desde la raíz de Móvil, en una máquina Linux con Swift y el Python del IDE: `python scripts/test_ide_link.py /ruta/al/repositorio/ISyCode`. Compila el cliente y el motor reales de la app y los pone a hablar con el servicio real del IDE, con un repositorio Git de prueba. No abre pantallas: en el iPhone hay que comprobar la cámara, el llavero, Tailscale y el regreso desde segundo plano.

## ISyCode IDE · Chat del IDE con PIN (versión anterior)

Para un IDE que todavía no tiene `/movil`. Está en **Tus computadoras**, con el modo desarrollador encendido.

En la PC abre un chat guardado, mantén pulsado el botón de la barra lateral y elige **Compartir chat con iPhone…**. La guía del IDE explica cómo dirigir una URL HTTPS privada al puerto local 8766. El teléfono necesita acceso a esa red. La dirección 127.0.0.1 en el iPhone apunta al propio teléfono.

1. Abre **Tus computadoras → Chat del IDE con PIN**. Introduce la URL HTTPS y el PIN de seis dígitos. Si ya tienes otro equipo vinculado, **Cambiar PIN** reemplaza el vínculo guardado. La app conserva un solo vínculo con este servicio.
2. Compara el **Key ID** del teléfono y el ID de la PC. Pulsa **Compartir este chat** en la PC solo si coinciden. El PIN es de un uso y caduca a los cinco minutos.
3. La vista muestra los últimos 80 mensajes de texto hasta 64 000 caracteres. Se actualiza cada dos segundos mientras está visible y activa. Al volver, recupera la ventana actual completa. El contenido puede quedar recortado y algunas claves y adjuntos se ocultan.
4. **Proponer a la PC** transmite texto de hasta 4000 caracteres. Si se pierde la respuesta, **Reintentar la misma propuesta** conserva el identificador y el texto. Revisa en la PC las propuestas pendientes antes de cerrar la app por completo. El estado de reintento vive en memoria.
5. En el escritorio elige **Rechazar** o **Copiar al borrador**. Al copiar todavía falta enviar desde la PC. Las herramientas y permisos se gestionan allí.

El vínculo caduca en una hora. Para revocarlo al instante, cierra el diálogo del escritorio. **Olvidar en este iPhone** borra la credencial local. Para recuperar el acceso usa otro PIN.

### Prueba de la versión anterior

Desde la raíz de Móvil, en una máquina con Python y Swift, ejecuta `python3 -B scripts/test_ide_chat.py /ruta/al/repositorio/ISyCode`. Usa SQLite temporal, el cliente Swift y un servidor HTTP local en puerto efímero. La prueba en iPhone debe comprobar además HTTPS privado, llavero, suspensión y retorno a la app.

## GUS con ISyCode IDE · 0.6.1

Conecta el iPhone a una PC con la versión del IDE que incluye GUS. En el chat del IDE toca **Activar GUS**. Elige la conexión y el modelo del chat para el coordinador y envía tu objetivo. Puedes desactivarlo tocando **GUS coordina**.

Para cada tarea revisa el texto y los límites en **Delegar con GUS**. Selecciona **Proveedor** y **Modelo** y comprueba el ID completo. **Aceptar y enviar** autoriza ese encargo una sola vez. **Rechazar** lo descarta. El IDE puede pedir autorización aparte para aplicar un cambio. Si falta un modelo, revisa las conexiones en la PC y vuelve a proponer el encargo.

Con **/movil todo**, toca **Tareas** para ver los estados, los modelos asignados y las entregas de la carpeta. Puedes volver a la conversación desde cada tarea. Con acceso a un solo chat puedes decidir sus encargos sin ver los de otras conversaciones. El IDE debe seguir abierto.
