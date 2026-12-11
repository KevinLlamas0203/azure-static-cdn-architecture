# azure-static-cdn-architecture

Dashboard estático **StreamMetrics** desplegado en Azure con dos cuentas de almacenamiento y HTTPS. Los archivos multimedia viven en un contenedor privado y se sirven con un token SAS de solo lectura (Opción A). La CDN (Opción B, Azure Front Door) quedó diseñada y configurada, pero Azure no permite crearla en una suscripción de prueba gratis.

## Estado real del despliegue (10/12/2026)

| Recurso | Estado |
|---|---|
| Grupo de recursos `rg-practica-cdn` (East US) | Creado |
| `stmediaapp230110`, contenedor `media` privado con `topologia.png` | Creado. Acceso directo: **403 PublicAccessNotPermitted** |
| `stfrontendapp230110`, sitio estático en `$web` | Creado: https://stfrontendapp230110.z13.web.core.windows.net/ |
| Token SAS de solo lectura para `topologia.png` | Generado (permiso `r`, solo HTTPS, 8 horas). Respuesta **200** con la imagen |
| Proveedor `Microsoft.Cdn` | Registrado |
| Azure Front Door Standard `afd-practica-cdn` | **No se pudo crear.** El despliegue falló con `BadRequest: Free Trial and Student account is forbidden for Azure Frontdoor resources.` |

Todo se hizo desde el portal de Azure, porque Cloud Shell no inició en esta cuenta. Los comandos de la sección 3 son el equivalente en Azure CLI.

> **Nota sobre el servicio de CDN:** la guía menciona "Azure CDN". Desde el 15 de agosto de 2025 Azure CDN clásico (Microsoft) ya no permite crear perfiles nuevos y se retira el 30 de septiembre de 2027; Azure CDN de Akamai se retiró el 31 de octubre de 2023. Por eso esta práctica usa **Azure Front Door Standard**, que es el servicio de CDN vigente de Microsoft (endpoint `*.azurefd.net`, caché en el borde, HTTPS administrado).

## 1. Arquitectura

```
                         HTTPS (443)
  ┌──────────┐      ┌───────────────────────────┐
  │ Navegador│ ───▶ │ Azure Front Door Standard │  endpoint: <nombre>.azurefd.net
  └──────────┘      │  (CDN, caché, HTTP→HTTPS) │
                    └─────────────┬─────────────┘
                 ruta /*          │          ruta /media/*
          ┌───────────────────────┴───────────────────────┐
          ▼                                               ▼
┌──────────────────────────┐            ┌─────────────────────────────────┐
│ stfrontendapp230110         │            │ stmediaapp230110                   │
│ Sitio estático ($web)    │            │ Contenedor "media" (privado)    │
│ index.html, styles.css,  │            │ topologia.png                   │
│ script.js                │            │ Acceso público de blobs: OFF    │
└──────────────────────────┘            │ Front Door entra con identidad  │
                                        │ administrada + rol RBAC         │
                                        │ "Storage Blob Data Reader"      │
                                        └─────────────────────────────────┘
   Acceso directo al blob sin token ──────────────▶ 403 PublicAccessNotPermitted
   Acceso con SAS de solo lectura (Opción A) ─────▶ 200 OK  (desplegado)
   Front Door (Opción B) ───────────────────────────▶ diseñado, bloqueado en Free Trial
```

| Recurso | Función | Seguridad |
|---|---|---|
| `stfrontendapp230110` | Hospeda el sitio estático en `$web` | Solo HTTPS, TLS 1.2 |
| `stmediaapp230110` | Guarda la multimedia en el contenedor `media` | Acceso público deshabilitado, contenedor privado |
| Front Door Standard (no desplegado) | CDN con caché y HTTPS | Redirección HTTP→HTTPS, origen privado con identidad administrada (Opción B) |
| Token SAS | Acceso temporal de solo lectura a un blob (Opción A) | Permiso `r`, expiración corta, solo HTTPS |

## 2. Estructura del repositorio

```
azure-static-cdn-architecture/
├── index.html        # Estructura semántica del dashboard
├── styles.css        # Layout con Grid y componentes con Flexbox
├── script.js         # Lógica con querySelector y textContent
├── media/
│   └── topologia.png # Imagen que se sube al contenedor privado
└── README.md
```

## 3. Guía de despliegue (Azure CLI en Cloud Shell)

Variables usadas en todos los comandos:

```bash
RG=rg-practica-cdn
LOC=eastus
ST_MEDIA=stmediaapp230110
ST_WEB=stfrontendapp230110
AFD=afd-practica-cdn
EP=streammetrics-kll
```

### 3.1 Grupo de recursos

```bash
az group create --name $RG --location $LOC
```

### 3.2 Cuenta de multimedia con contenedor privado

```bash
az storage account create -g $RG -n $ST_MEDIA -l $LOC \
  --sku Standard_LRS --kind StorageV2 \
  --allow-blob-public-access false --https-only true --min-tls-version TLS1_2

az storage container create --account-name $ST_MEDIA -n media \
  --public-access off --auth-mode login

az storage blob upload --account-name $ST_MEDIA -c media \
  -n topologia.png -f media/topologia.png --auth-mode login
```

### 3.3 Cuenta del frontend con sitio estático

```bash
az storage account create -g $RG -n $ST_WEB -l $LOC \
  --sku Standard_LRS --kind StorageV2 --https-only true --min-tls-version TLS1_2

az storage blob service-properties update --account-name $ST_WEB \
  --static-website --index-document index.html --404-document index.html --auth-mode login

az storage blob upload-batch --account-name $ST_WEB -d '$web' -s . \
  --pattern "*.[hcj]*" --auth-mode login --overwrite
```

### 3.4 Opción A: token SAS de solo lectura

```bash
EXP=$(date -u -d "+8 hours" '+%Y-%m-%dT%H:%MZ')
SAS=$(az storage blob generate-sas --account-name $ST_MEDIA -c media -n topologia.png \
  --permissions r --expiry $EXP --https-only --as-user --auth-mode login -o tsv)
echo "https://$ST_MEDIA.blob.core.windows.net/media/topologia.png?$SAS"
```

En el portal: cuenta `stmediaapp230110` > Contenedores > `media` > menú de `topologia.png` > **Generate SAS** > Signing method *Account key*, Permissions *Read*, Allowed protocols *HTTPS only* > **Generate SAS token and URL**. La URL queda así (firma oculta):

```
https://stmediaapp230110.blob.core.windows.net/media/topologia.png?sp=r&st=2026-12-11T05:11:10Z&se=2026-12-11T13:26:10Z&spr=https&sv=2026-02-06&sr=b&sig=<oculto>
```

### 3.5 Opción B: Front Door con origen privado (no desplegable en Free Trial)

> En esta suscripción de prueba gratis el portal valida el formulario ("Validation passed"), pero el despliegue `Microsoft.AFDX` falla con `Free Trial and Student account is forbidden for Azure Frontdoor resources.` Se necesita una suscripción de pago por uso. Los comandos quedan como referencia.

```bash
az afd profile create -g $RG --profile-name $AFD --sku Standard_AzureFrontDoor
az afd endpoint create -g $RG --profile-name $AFD --endpoint-name $EP --enabled-state Enabled

# Identidad administrada del perfil y rol de lectura sobre la cuenta de multimedia
az afd profile update -g $RG --profile-name $AFD --identity-type SystemAssigned
PID=$(az afd profile show -g $RG --profile-name $AFD --query identity.principalId -o tsv)
MEDIA_ID=$(az storage account show -g $RG -n $ST_MEDIA --query id -o tsv)
az role assignment create --assignee-object-id $PID --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Reader" --scope $MEDIA_ID

# Grupo de orígenes del sitio web (ruta /*)
WEB_HOST=$(az storage account show -n $ST_WEB --query primaryEndpoints.web -o tsv | sed 's#https://##;s#/##')
az afd origin-group create -g $RG --profile-name $AFD --origin-group-name og-web \
  --probe-request-type HEAD --probe-protocol Https --probe-interval-in-seconds 100 --probe-path / \
  --sample-size 4 --successful-samples-required 3 --additional-latency-in-milliseconds 50
az afd origin create -g $RG --profile-name $AFD --origin-group-name og-web --origin-name web \
  --host-name $WEB_HOST --origin-host-header $WEB_HOST --https-port 443 --priority 1 --weight 1000
az afd route create -g $RG --profile-name $AFD --endpoint-name $EP --route-name ruta-web \
  --origin-group og-web --patterns-to-match "/*" --supported-protocols Http Https \
  --https-redirect Enabled --forwarding-protocol HttpsOnly --link-to-default-domain Enabled \
  --enable-caching true --query-string-caching-behavior IgnoreQueryString

# Grupo de orígenes de multimedia (ruta /media/*), autenticado con la identidad administrada
MEDIA_HOST=$ST_MEDIA.blob.core.windows.net
az afd origin-group create -g $RG --profile-name $AFD --origin-group-name og-media \
  --probe-request-type HEAD --probe-protocol Https --probe-interval-in-seconds 100 --probe-path /media/topologia.png \
  --sample-size 4 --successful-samples-required 3 --additional-latency-in-milliseconds 50
az afd origin create -g $RG --profile-name $AFD --origin-group-name og-media --origin-name media \
  --host-name $MEDIA_HOST --origin-host-header $MEDIA_HOST --https-port 443 --priority 1 --weight 1000
#   La autenticación de origen (identidad asignada por el sistema, scope
#   https://storage.azure.com/.default) se activa en el portal:
#   Front Door > Grupos de orígenes > og-media > Autenticación > Identidad administrada.
az afd route create -g $RG --profile-name $AFD --endpoint-name $EP --route-name ruta-media \
  --origin-group og-media --patterns-to-match "/media/*" --supported-protocols Http Https \
  --https-redirect Enabled --forwarding-protocol HttpsOnly --link-to-default-domain Enabled \
  --enable-caching true --query-string-caching-behavior IgnoreQueryString
```

### 3.6 Limpieza al terminar

```bash
az group delete --name $RG --yes --no-wait
```

## 4. Justificación técnica

### Grid frente a Flexbox

- **Grid** se usa en `.layout` porque el dashboard es un problema de **dos dimensiones**: filas (header, cuerpo, footer) y columnas (sidebar de 240 px y contenido flexible). Con `grid-template-areas` la estructura se lee en el CSS y se reordena en móvil con una sola media query, sin tocar el HTML.
- **Flexbox** se usa en la barra de navegación, la lista del sidebar, el formulario y las tarjetas porque son problemas de **una dimensión**: alinear elementos en una fila o columna y repartir el espacio sobrante. En `.cards`, `flex: 1 1 180px` con `flex-wrap` hace que las tarjetas crezcan y bajen de línea solas según el ancho.

### Prevención de XSS

- Todo el texto dinámico se escribe con `textContent`, que trata la cadena como texto plano: el navegador nunca la interpreta como HTML ni ejecuta scripts.
- No se usa `innerHTML`, `outerHTML`, `insertAdjacentHTML` ni `document.write`.
- Los elementos se crean con `document.createElement` y se seleccionan con `querySelector`.
- Una política CSP (`script-src 'self'; object-src 'none'`) bloquea scripts en línea y de otros dominios como segunda capa de defensa.
- La sección "Seguridad DOM" del dashboard permite probarlo: la carga `<script>alert('xss')</script><img src=x onerror=alert(1)>` aparece como texto y el contador de nodos hijos sigue en 0 elementos nuevos.

## 5. Pruebas

| # | Prueba | Comando o acción | Resultado esperado |
|---|---|---|---|
| 1 | Acceso directo al blob privado | `curl -I https://stmediaapp230110.blob.core.windows.net/media/topologia.png` | `403` (PublicAccessNotPermitted) |
| 2 | Acceso con SAS | `curl -I "<url>?<sas>"` | `200 OK` |
| 3 | Imagen vía CDN | `curl -I https://<endpoint>.azurefd.net/media/topologia.png` | `200 OK` |
| 4 | Redirección a HTTPS | `curl -I http://<endpoint>.azurefd.net/` | `307/308` hacia `https://` |
| 5 | Caché en el borde | Repetir la prueba 3 dos veces | `X-Cache: TCP_MISS` y luego `TCP_HIT`, con cabecera `Cache-Control` |
| 6 | XSS | Enviar la carga en "Seguridad DOM" | Se muestra como texto y no aparece ninguna alerta |

### Resultados obtenidos

| # | Resultado |
|---|---|
| 1 | **Pasó.** El navegador recibió el XML de error `PublicAccessNotPermitted` (403). |
| 2 | **Pasó.** La URL con SAS abrió `topologia.png` (1600×900). |
| 3 a 5 | **No se pudieron ejecutar**: Azure no permite Front Door en la prueba gratis. En una suscripción de pago la primera petición devolvería `X-Cache: TCP_MISS` (la CDN va al origen) y la segunda `TCP_HIT` (la sirve desde el borde), siempre que `Cache-Control` permita guardar la respuesta. |
| 6 | **Pasó.** La carga aparece como texto en el sitio estático y el contador marca 0 nodos hijos creados. |
| Extra | El sitio en `$web` carga sin la imagen, porque la ruta `/media/` solo existe detrás de Front Door. Es el comportamiento esperado sin CDN. |

## 6. Preguntas de análisis

**K1. ¿Por qué separar el frontend y la multimedia en dos cuentas de almacenamiento?**
Porque tienen necesidades de seguridad distintas. El sitio estático debe ser legible por cualquiera, mientras que la multimedia debe estar cerrada al público. Con cuentas separadas se puede deshabilitar el acceso anónimo en toda la cuenta de multimedia sin afectar al sitio, se aplican roles RBAC distintos y un error de configuración en una no expone la otra. También facilita medir costos y escalar cada una por separado.

**K2. ¿Qué diferencia hay entre proteger el acceso con SAS y con un origen privado en la CDN?**
Un **SAS** es una firma en la URL que da permisos concretos (aquí solo lectura) hasta una fecha de expiración; sirve para compartir un archivo de forma temporal, pero quien tenga la URL puede usarla hasta que caduque. El **origen privado** hace que el blob solo acepte a Front Door, que se autentica con su identidad administrada y el rol Storage Blob Data Reader; el usuario nunca ve credenciales, el acceso no caduca y todo el tráfico pasa por la caché y el HTTPS de la CDN.

**K3. ¿Qué beneficios aporta la CDN a esta arquitectura?**
Reduce la latencia porque sirve el contenido desde el punto de presencia más cercano, baja la carga y la salida de datos de las cuentas de almacenamiento gracias a la caché, entrega HTTPS con certificado administrado, permite redirigir HTTP a HTTPS y concentra en un solo dominio el sitio y la multimedia, lo que también ayuda a la política CSP.

## 7. Reflexión

**L1.** La práctica muestra que un sitio estático puede ser seguro sin servidor de aplicaciones si se combinan bien almacenamiento privado, identidades y una CDN.

**L2.** La parte más delicada fue el acceso a la multimedia: deshabilitar el acceso público rompe la imagen hasta que se usa un SAS o Front Door recibe su identidad y el rol de lectura. Además, las suscripciones de prueba gratis no permiten crear Front Door, así que en la práctica el SAS fue la única forma de servir el archivo privado sin costo.

**L3.** Como mejora quedaría usar un dominio propio con certificado administrado, reglas de WAF (disponibles en Premium) y automatizar todo el despliegue con Bicep o GitHub Actions.
