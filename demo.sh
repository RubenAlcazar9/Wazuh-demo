#!/usr/bin/env bash
# Demo de Wazuh en Docker: un servidor Wazuh completo + un servidor "víctima"
# vigilado por un agente + un "atacante" que lanza fuerza bruta SSH.
#
# Uso: ./demo.sh <comando>     (./demo.sh ayuda para ver la lista)
set -euo pipefail

WAZUH_VERSION="4.14.11"
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STACK="$RAIZ/wazuh-docker/single-node"
URL="https://localhost"

verde()   { printf '\033[1;32m%s\033[0m\n' "$*"; }
amarillo(){ printf '\033[1;33m%s\033[0m\n' "$*"; }
rojo()    { printf '\033[1;31m%s\033[0m\n' "$*" >&2; }
paso()    { printf '\n\033[1;34m==> %s\033[0m\n' "$*"; }

# --- Docker con o sin sudo ---------------------------------------------------
if ! command -v docker >/dev/null 2>&1; then
  rojo "No encuentro Docker. Instálalo con:"
  rojo "  sudo apt install -y docker.io docker-compose-v2"
  exit 1
fi
if docker info >/dev/null 2>&1; then SUDO=""; else SUDO="sudo"; fi
if $SUDO docker compose version >/dev/null 2>&1; then
  COMPOSE="$SUDO docker compose"
elif command -v docker-compose >/dev/null 2>&1; then
  COMPOSE="$SUDO docker-compose"
else
  rojo "Falta Docker Compose. Instálalo con: sudo apt install -y docker-compose-v2"
  exit 1
fi

dc() { (cd "$STACK" && $COMPOSE "$@"); }

necesita_instalacion() {
  if [ ! -d "$STACK" ]; then
    rojo "La demo no está instalada. Ejecuta primero: ./demo.sh instalar"
    exit 1
  fi
}

esperar_dashboard() {
  paso "Esperando a que arranque el dashboard (suele tardar 1-3 minutos)"
  for _ in $(seq 1 90); do
    codigo=$(curl -sk -o /dev/null -w '%{http_code}' "$URL" || true)
    if [ "$codigo" = "200" ] || [ "$codigo" = "302" ]; then
      verde "Dashboard listo."
      return 0
    fi
    printf '.'
    sleep 4
  done
  echo
  amarillo "El dashboard aún no responde. Espera un poco más y abre $URL"
}

resumen() {
  echo
  verde "============================================================"
  verde " Dashboard:  $URL   (acepta el aviso de certificado)"
  verde " Usuario:    admin"
  verde " Contraseña: SecretPassword"
  verde "============================================================"
  echo "Siguientes pasos:  ./demo.sh ataque   |   ./demo.sh fichero"
}

# --- Comandos ------------------------------------------------------------------
instalar() {
  command -v git >/dev/null || { rojo "Falta git: sudo apt install -y git"; exit 1; }

  paso "Ajustando vm.max_map_count (lo necesita el indexador)"
  sudo sysctl -w vm.max_map_count=262144 >/dev/null

  if [ ! -d "$RAIZ/wazuh-docker" ]; then
    paso "Descargando el despliegue oficial de Wazuh $WAZUH_VERSION para Docker"
    git clone --depth 1 -b "v$WAZUH_VERSION" https://github.com/wazuh/wazuh-docker.git "$RAIZ/wazuh-docker"
  fi

  if [ ! -f "$STACK/config/wazuh_indexer_ssl_certs/root-ca.pem" ]; then
    paso "Generando los certificados internos"
    dc -f generate-indexer-certs.yml run --rm generator
  fi

  paso "Activando la respuesta automática (bloqueo de IP) en el servidor"
  local conf="$STACK/config/wazuh_cluster/wazuh_manager.conf"
  if ! grep -q "demo-wazuh" "$conf"; then
    # Inserta nuestro bloque justo antes del primer </ossec_config>
    awk 'NR == FNR { bloque = bloque $0 "\n"; next }
         !hecho && /<\/ossec_config>/ { printf "%s", bloque; hecho = 1 }
         { print }' "$RAIZ/demo/active-response.xml" "$conf" > "$RAIZ/.tmp-manager.conf"
    $SUDO cp "$RAIZ/.tmp-manager.conf" "$conf"
    rm -f "$RAIZ/.tmp-manager.conf"
  fi

  paso "Desactivando el detector de vulnerabilidades (su base de datos ocupa ~9 GB)"
  $SUDO sed -i '/<vulnerability-detection>/,/<\/vulnerability-detection>/ s|<enabled>yes</enabled>|<enabled>no</enabled>|' "$conf"

  paso "Añadiendo la víctima y el atacante al despliegue"
  cp "$RAIZ/demo/docker-compose.override.yml" "$STACK/docker-compose.override.yml"

  paso "Descargando imágenes y arrancando (la primera vez tarda: son unos GB)"
  dc up -d --build

  esperar_dashboard
  resumen
}

arrancar() { necesita_instalacion; sudo sysctl -w vm.max_map_count=262144 >/dev/null; dc start; esperar_dashboard; resumen; }
parar()    { necesita_instalacion; dc stop; verde "Parado. Vuelve a arrancarlo con ./demo.sh arrancar"; }

estado() {
  necesita_instalacion
  paso "Contenedores"
  dc ps
  paso "Agentes registrados en el servidor"
  dc exec -T wazuh.manager /var/ossec/bin/agent_control -l || true
}

ataque() {
  necesita_instalacion
  paso "Lanzando fuerza bruta SSH contra la víctima desde el contenedor atacante"
  dc run --rm atacante
  echo
  echo "En el dashboard: Threat Hunting > Events y busca:  rule.id:5712"
  echo "Para repetir el ataque:  ./demo.sh desbloquear"
}

desbloquear() {
  necesita_instalacion
  dc exec -T victima sh -c 'iptables -F INPUT; iptables -F FORWARD' || true
  verde "Reglas de bloqueo borradas en la víctima."
}

fichero() {
  necesita_instalacion
  paso "Simulando que un atacante modifica la web y sube un fichero"
  dc exec -T victima sh -c '
    echo "<p>hackeado $(date +%H:%M:%S)</p>" >> /var/www/demo/index.html
    echo "<?php // fichero sospechoso de prueba ?>" > /var/www/demo/shell.php
    ls -l /var/www/demo'
  echo
  echo "En el dashboard: File Integrity Monitoring > agente victima > Events"
}

logs() { necesita_instalacion; dc exec -T victima tail -n 20 /var/log/auth.log; }

borrar() {
  necesita_instalacion
  amarillo "Esto borra contenedores, datos e imágenes de la demo para liberar espacio."
  read -r -p "¿Seguro? (s/N) " r
  [ "$r" = "s" ] || [ "$r" = "S" ] || { echo "Cancelado."; exit 0; }
  dc --profile ataque down -v --rmi all || true
  $SUDO rm -rf "$RAIZ/wazuh-docker"
  verde "Demo borrada. Para volver a montarla: ./demo.sh instalar"
}

ayuda() {
  cat <<'EOF'
Comandos:
  ./demo.sh instalar     Primera vez: descarga y arranca todo (~10-15 min)
  ./demo.sh arrancar     Arranca la demo ya instalada (~2 min)
  ./demo.sh parar        Para los contenedores (no borra nada)
  ./demo.sh estado       Muestra contenedores y agentes conectados
  ./demo.sh ataque       Fuerza bruta SSH contra la víctima -> alerta y bloqueo
  ./demo.sh desbloquear  Quita el bloqueo para repetir el ataque
  ./demo.sh fichero      Modifica ficheros vigilados -> alerta de integridad
  ./demo.sh logs         Últimas líneas de /var/log/auth.log de la víctima
  ./demo.sh borrar       Borra todo (contenedores, datos e imágenes)
EOF
}

case "${1:-ayuda}" in
  instalar) instalar ;;
  arrancar) arrancar ;;
  parar) parar ;;
  estado) estado ;;
  ataque) ataque ;;
  desbloquear) desbloquear ;;
  fichero) fichero ;;
  logs) logs ;;
  borrar) borrar ;;
  *) ayuda ;;
esac
