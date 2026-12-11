#!/usr/bin/env bash
# Despliegue de la práctica: Storage privado + sitio estático + Azure Front Door Standard.
# Uso en Azure Cloud Shell:  bash deploy.sh storage   |   bash deploy.sh frontdoor   |   bash deploy.sh rbac   |   bash deploy.sh pruebas
set -euo pipefail

RG=rg-practica-cdn
LOC=eastus
ST_MEDIA=stmediaapp230110
ST_WEB=stfrontendapp230110
AFD=afd-practica-cdn
EP=streammetrics-kll

paso() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

storage() {
  paso "1. Grupo de recursos $RG"
  az group create -n $RG -l $LOC -o table

  paso "2. Cuenta de multimedia $ST_MEDIA (acceso público de blobs deshabilitado)"
  az storage account create -g $RG -n $ST_MEDIA -l $LOC --sku Standard_LRS --kind StorageV2 \
    --allow-blob-public-access false --https-only true --min-tls-version TLS1_2 -o table
  KEY=$(az storage account keys list -g $RG -n $ST_MEDIA --query [0].value -o tsv)
  az storage container create --account-name $ST_MEDIA --account-key "$KEY" -n media --public-access off -o table
  az storage blob upload --account-name $ST_MEDIA --account-key "$KEY" -c media -n topologia.png \
    -f media/topologia.png --content-type image/png --content-cache-control "public, max-age=3600" --overwrite -o none
  az storage account show -g $RG -n $ST_MEDIA --query "{nombre:name, accesoPublicoBlobs:allowBlobPublicAccess, soloHttps:enableHttpsTrafficOnly, tls:minimumTlsVersion}" -o table
  az storage container show --account-name $ST_MEDIA --account-key "$KEY" -n media --query "{contenedor:name, accesoPublico:properties.publicAccess}" -o table

  paso "3. Cuenta del frontend $ST_WEB con sitio estático"
  az storage account create -g $RG -n $ST_WEB -l $LOC --sku Standard_LRS --kind StorageV2 \
    --https-only true --min-tls-version TLS1_2 -o table
  WKEY=$(az storage account keys list -g $RG -n $ST_WEB --query [0].value -o tsv)
  az storage blob service-properties update --account-name $ST_WEB --account-key "$WKEY" \
    --static-website --index-document index.html --404-document index.html -o none
  for f in index.html styles.css script.js; do
    case $f in *.html) ct=text/html;; *.css) ct=text/css;; *.js) ct=application/javascript;; esac
    az storage blob upload --account-name $ST_WEB --account-key "$WKEY" -c '$web' -n $f -f $f \
      --content-type "$ct; charset=utf-8" --content-cache-control "public, max-age=300" --overwrite -o none
  done
  az storage blob list --account-name $ST_WEB --account-key "$WKEY" -c '$web' --query "[].{archivo:name, tipo:properties.contentSettings.contentType}" -o table
  az storage account show -g $RG -n $ST_WEB --query primaryEndpoints.web -o tsv
}

frontdoor() {
  paso "4. Perfil de Azure Front Door Standard y endpoint"
  az afd profile create -g $RG --profile-name $AFD --sku Standard_AzureFrontDoor -o table
  az afd endpoint create -g $RG --profile-name $AFD --endpoint-name $EP --enabled-state Enabled -o table

  WEB_HOST=$(az storage account show -g $RG -n $ST_WEB --query primaryEndpoints.web -o tsv | sed 's#https://##;s#/##')
  MEDIA_HOST=$ST_MEDIA.blob.core.windows.net

  paso "5. Origen del sitio estático (ruta /*)"
  az afd origin-group create -g $RG --profile-name $AFD --origin-group-name og-web \
    --probe-request-type HEAD --probe-protocol Https --probe-interval-in-seconds 100 --probe-path / \
    --sample-size 4 --successful-samples-required 3 --additional-latency-in-milliseconds 50 -o none
  az afd origin create -g $RG --profile-name $AFD --origin-group-name og-web --origin-name web \
    --host-name "$WEB_HOST" --origin-host-header "$WEB_HOST" --http-port 80 --https-port 443 \
    --priority 1 --weight 1000 --enabled-state Enabled -o table

  paso "6. Origen privado de multimedia (ruta /media/*)"
  az afd origin-group create -g $RG --profile-name $AFD --origin-group-name og-media \
    --probe-request-type HEAD --probe-protocol Https --probe-interval-in-seconds 100 --probe-path /media/topologia.png \
    --sample-size 4 --successful-samples-required 3 --additional-latency-in-milliseconds 50 -o none
  az afd origin create -g $RG --profile-name $AFD --origin-group-name og-media --origin-name media \
    --host-name "$MEDIA_HOST" --origin-host-header "$MEDIA_HOST" --http-port 80 --https-port 443 \
    --priority 1 --weight 1000 --enabled-state Enabled -o table

  paso "7. Rutas con HTTPS, redirección HTTP->HTTPS y caché"
  az afd route create -g $RG --profile-name $AFD --endpoint-name $EP --route-name ruta-web \
    --origin-group og-web --patterns-to-match "/*" --supported-protocols Http Https \
    --https-redirect Enabled --forwarding-protocol HttpsOnly --link-to-default-domain Enabled \
    --enable-caching true --query-string-caching-behavior IgnoreQueryString -o none
  az afd route create -g $RG --profile-name $AFD --endpoint-name $EP --route-name ruta-media \
    --origin-group og-media --patterns-to-match "/media/*" --supported-protocols Http Https \
    --https-redirect Enabled --forwarding-protocol HttpsOnly --link-to-default-domain Enabled \
    --enable-caching true --query-string-caching-behavior IgnoreQueryString -o none
  az afd route list -g $RG --profile-name $AFD --endpoint-name $EP \
    --query "[].{ruta:name, patrones:join(',',patternsToMatch), redireccionHttps:httpsRedirect, protocoloOrigen:forwardingProtocol}" -o table
  az afd endpoint show -g $RG --profile-name $AFD --endpoint-name $EP --query hostName -o tsv
}

rbac() {
  paso "8. Rol Storage Blob Data Reader para la identidad administrada de Front Door"
  PID=$(az resource show -g $RG -n $AFD --resource-type Microsoft.Cdn/profiles --query identity.principalId -o tsv)
  echo "principalId de Front Door: $PID"
  az role assignment create --assignee-object-id "$PID" --assignee-principal-type ServicePrincipal \
    --role "Storage Blob Data Reader" \
    --scope "$(az storage account show -g $RG -n $ST_MEDIA --query id -o tsv)" -o table
}

sas() {
  paso "Opción A: token SAS de solo lectura (2 horas)"
  KEY=$(az storage account keys list -g $RG -n $ST_MEDIA --query [0].value -o tsv)
  EXP=$(date -u -d "+2 hours" '+%Y-%m-%dT%H:%MZ')
  TOKEN=$(az storage blob generate-sas --account-name $ST_MEDIA --account-key "$KEY" -c media -n topologia.png \
    --permissions r --expiry "$EXP" --https-only -o tsv)
  echo "https://$ST_MEDIA.blob.core.windows.net/media/topologia.png?$TOKEN" > sas_url.txt
  echo "URL con SAS guardada en sas_url.txt (permiso: r, expira: $EXP)"
}

pruebas() {
  HOST=$(az afd endpoint show -g $RG --profile-name $AFD --endpoint-name $EP --query hostName -o tsv)
  paso "Prueba 1: acceso directo al blob privado (esperado 403)"
  curl -s -o /dev/null -w "HTTP %{http_code}\n" "https://$ST_MEDIA.blob.core.windows.net/media/topologia.png"
  curl -s "https://$ST_MEDIA.blob.core.windows.net/media/topologia.png" | head -c 300; echo
  paso "Prueba 2: acceso con SAS (esperado 200)"
  [ -f sas_url.txt ] || sas
  curl -s -o /dev/null -w "HTTP %{http_code}  tipo=%{content_type}\n" "$(cat sas_url.txt)"
  paso "Prueba 3: imagen vía Front Door (esperado 200)"
  curl -sI "https://$HOST/media/topologia.png" | grep -iE '^(HTTP|content-type|cache-control|x-cache|x-azure-ref)'
  paso "Prueba 4: segunda petición, debe salir de la caché (TCP_HIT)"
  curl -sI "https://$HOST/media/topologia.png" | grep -iE '^(HTTP|cache-control|x-cache|age)'
  paso "Prueba 5: redirección de HTTP a HTTPS"
  curl -sI "http://$HOST/" | grep -iE '^(HTTP|location)'
  paso "Prueba 6: sitio estático vía Front Door"
  curl -sI "https://$HOST/" | grep -iE '^(HTTP|content-type|cache-control|x-cache)'
  echo; echo "Sitio: https://$HOST/"
}

case "${1:-}" in
  storage) storage ;;
  frontdoor) frontdoor ;;
  rbac) rbac ;;
  sas) sas ;;
  pruebas) pruebas ;;
  *) echo "Uso: bash deploy.sh {storage|frontdoor|rbac|sas|pruebas}"; exit 1 ;;
esac
