#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# TopRouter — Instalador Criptografado para Ubuntu Server (HTTPS + Docker + OSRM)
# Uso:
#   ./install.sh                                          # Pergunta domínio HTTPS (ou HTTP :5000)
#   ./install.sh --dominio epros.piekas.com         # HTTPS automático Let's Encrypt (80/443)
#   ./install.sh --dominio epros.piekas.com --porta-https 8443  # HTTPS em porta customizada
#   ./install.sh --sem-https --porta 5000                 # Apenas HTTP (uso em LAN/VPN)
#   ./install.sh --brasil                                 # OSRM Brasil inteiro (8+ GB RAM)
#   ./install.sh --sem-osrm                               # Sem OSRM local (usa OSRM público)
# ==============================================================================

USE_OSRM=true
MAP_REGION="sul-latest"
PORT="5000"
DOMAIN=""
HTTPS_PORT="443"
NO_HTTPS=false
INSTALL_DIR="${TOPROUTER_HOME:-/opt/toprouter}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --brasil) MAP_REGION="brazil-latest"; shift ;;
    --sem-osrm) USE_OSRM=false; shift ;;
    --porta) PORT="${2:-5000}"; shift 2 ;;
    --dominio) DOMAIN="${2:-}"; shift 2 ;;
    --porta-https) HTTPS_PORT="${2:-443}"; shift 2 ;;
    --sem-https) NO_HTTPS=true; shift ;;
    *) echo "Opção desconhecida: $1"; exit 1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENC_FILE="${SCRIPT_DIR}/toprouter.pkg.enc"
SHA_FILE="${SCRIPT_DIR}/toprouter.pkg.enc.sha256"

if [[ ! -f "$ENC_FILE" ]]; then
  echo "Erro: arquivo toprouter.pkg.enc não encontrado em ${SCRIPT_DIR}."
  exit 1
fi

echo "==> [1/6] Verificando dependências (openssl, curl, docker)..."
if ! command -v openssl >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
  sudo apt-get update -y
  sudo apt-get install -y openssl curl ca-certificates
fi

if ! command -v docker >/dev/null 2>&1; then
  echo "Instalando Docker oficial..."
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker "$USER" || true
fi

DOCKER_CMD="docker"
if ! docker ps >/dev/null 2>&1; then
  DOCKER_CMD="sudo docker"
fi

echo "==> [2/6] Verificando integridade do pacote criptografado..."
if [[ -f "$SHA_FILE" ]]; then
  (cd "$SCRIPT_DIR" && sha256sum -c "$SHA_FILE")
fi

# Solicita senha de forma oculta (ou usa TOPROUTER_INSTALL_PASS se fornecida via ambiente)
if [[ -z "${TOPROUTER_INSTALL_PASS:-}" ]]; then
  echo ""
  read -r -s -p "Digite a senha de instalação do TopRouter: " TOPROUTER_INSTALL_PASS
  echo ""
fi

if [[ -z "$TOPROUTER_INSTALL_PASS" ]]; then
  echo "Erro: senha obrigatória."
  exit 1
fi

# Pergunta domínio DDNS para HTTPS automático se não foi passado por flag
if [[ "$NO_HTTPS" == "false" && -z "$DOMAIN" && -t 0 ]]; then
  echo ""
  echo "Configuração de acesso WAN seguro (HTTPS automático via Caddy / Let's Encrypt):"
  read -r -p "Informe seu domínio DDNS (ex.: epros.piekas.com) ou Enter para HTTP na porta ${PORT}: " DOMAIN
fi
DOMAIN="$(echo "$DOMAIN" | xargs)"

# Diretório temporário em RAM (/dev/shm) com limpeza automática garantida
TMP_BASE="/tmp"
if [[ -d /dev/shm && -w /dev/shm ]]; then
  TMP_BASE="/dev/shm"
fi
WORK_DIR="$(mktemp -d "${TMP_BASE}/toprouter_dec.XXXXXX")"
cleanup() {
  unset TOPROUTER_INSTALL_PASS || true
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

echo "==> [3/6] Descriptografando pacote (AES-256-CBC / PBKDF2)..."
export TOPROUTER_INSTALL_PASS
if ! openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 \
  -in "$ENC_FILE" -out "${WORK_DIR}/toprouter.pkg.tar.gz" -pass env:TOPROUTER_INSTALL_PASS 2>/dev/null; then
  echo "ERRO: Senha incorreta ou pacote inválido."
  exit 1
fi

tar -xzf "${WORK_DIR}/toprouter.pkg.tar.gz" -C "$WORK_DIR"
rm -f "${WORK_DIR}/toprouter.pkg.tar.gz"

echo "==> [4/6] Montando imagem Docker local do TopRouter..."
$DOCKER_CMD build -t toprouter-server:installed -f "${WORK_DIR}/Dockerfile.runtime" "$WORK_DIR"

# Apaga imediatamente o conteúdo descriptografado após gerar a imagem
rm -rf "$WORK_DIR"

sudo mkdir -p "$INSTALL_DIR/osrm-data"
sudo chown -R "$USER":"$USER" "$INSTALL_DIR"

if [[ "$USE_OSRM" == "true" ]]; then
  echo "==> [5/6] Preparando motor OSRM próprio (${MAP_REGION})..."
  PBF_FILE="${INSTALL_DIR}/osrm-data/${MAP_REGION}.osm.pbf"
  if [[ "$MAP_REGION" == "brazil-latest" ]]; then
    MAP_URL="https://download.geofabrik.de/south-america/brazil-latest.osm.pbf"
  else
    MAP_URL="https://download.geofabrik.de/south-america/brazil/sul-latest.osm.pbf"
  fi

  if [[ ! -f "$PBF_FILE" ]]; then
    echo "Baixando mapa (${MAP_URL})..."
    curl -L --progress-bar -o "$PBF_FILE" "$MAP_URL"
  fi

  if [[ ! -f "${INSTALL_DIR}/osrm-data/${MAP_REGION}.osrm.cells" ]]; then
    echo "Processando grafo viário OSRM (apenas na 1ª instalação)..."
    $DOCKER_CMD run --rm -t -v "${INSTALL_DIR}/osrm-data:/data" ghcr.io/project-osrm/osrm-backend:latest \
      osrm-extract -p /opt/car.lua "/data/${MAP_REGION}.osm.pbf"
    $DOCKER_CMD run --rm -t -v "${INSTALL_DIR}/osrm-data:/data" ghcr.io/project-osrm/osrm-backend:latest \
      osrm-partition "/data/${MAP_REGION}.osrm"
    $DOCKER_CMD run --rm -t -v "${INSTALL_DIR}/osrm-data:/data" ghcr.io/project-osrm/osrm-backend:latest \
      osrm-customize "/data/${MAP_REGION}.osrm"
  fi

  OSRM_ENV_URL="http://osrm-backend:5000"
  COMPOSE_PROFILE="--profile osrm"
else
  echo "==> [5/6] Modo --sem-osrm selecionado (usando OSRM público)."
  OSRM_ENV_URL="http://router.project-osrm.org"
  COMPOSE_PROFILE=""
fi

if [[ -n "$DOMAIN" && "$NO_HTTPS" == "false" ]]; then
  if [[ "$HTTPS_PORT" == "443" ]]; then
    CADDY_SITE="${DOMAIN}"
    CADDY_PORTS="      - \"80:80\"\n      - \"443:443\"\n      - \"443:443/udp\""
    PUBLIC_URL="https://${DOMAIN}"
  else
    CADDY_SITE="https://${DOMAIN}:${HTTPS_PORT}"
    CADDY_PORTS="      - \"80:80\"\n      - \"${HTTPS_PORT}:${HTTPS_PORT}\""
    PUBLIC_URL="https://${DOMAIN}:${HTTPS_PORT}"
  fi

  cat > "${INSTALL_DIR}/Caddyfile" <<EOF
${CADDY_SITE} {
    encode zstd gzip
    reverse_proxy toprouter:5000 {
        health_uri /api/health
        health_interval 15s
        health_timeout 5s
        header_up X-Real-IP {remote_host}
    }
}
EOF

  cat > "${INSTALL_DIR}/docker-compose.yml" <<EOF
services:
  caddy:
    image: caddy:2-alpine
    container_name: toprouter-caddy
    restart: always
    ports:
$(printf "$CADDY_PORTS")
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - caddy_data:/data
      - caddy_config:/config
    depends_on:
      toprouter:
        condition: service_healthy

  toprouter:
    image: toprouter-server:installed
    container_name: toprouter-server
    restart: always
    expose:
      - "5000"
    environment:
      - ASPNETCORE_ENVIRONMENT=Production
      - ASPNETCORE_URLS=http://0.0.0.0:5000
      - Storage__RootPath=/data
      - TOPROUTER_OSRM_URL=${OSRM_ENV_URL}
    volumes:
      - toprouter_data:/data

  osrm-backend:
    image: ghcr.io/project-osrm/osrm-backend:latest
    container_name: toprouter-osrm
    restart: always
    expose:
      - "5000"
    volumes:
      - ./osrm-data:/data
    command: osrm-routed --algorithm mld --max-table-size 500 --max-viaroute-size 500 /data/${MAP_REGION}.osrm
    profiles:
      - osrm

volumes:
  toprouter_data:
  caddy_data:
  caddy_config:
EOF
else
  IP_LOCAL=$(hostname -I | awk '{print $1}')
  PUBLIC_URL="http://${IP_LOCAL}:${PORT}"
  cat > "${INSTALL_DIR}/docker-compose.yml" <<EOF
services:
  toprouter:
    image: toprouter-server:installed
    container_name: toprouter-server
    restart: always
    ports:
      - "${PORT}:5000"
    environment:
      - ASPNETCORE_ENVIRONMENT=Production
      - ASPNETCORE_URLS=http://0.0.0.0:5000
      - Storage__RootPath=/data
      - TOPROUTER_OSRM_URL=${OSRM_ENV_URL}
    volumes:
      - toprouter_data:/data

  osrm-backend:
    image: ghcr.io/project-osrm/osrm-backend:latest
    container_name: toprouter-osrm
    restart: always
    expose:
      - "5000"
    volumes:
      - ./osrm-data:/data
    command: osrm-routed --algorithm mld --max-table-size 500 --max-viaroute-size 500 /data/${MAP_REGION}.osrm
    profiles:
      - osrm

volumes:
  toprouter_data:
EOF
fi

echo "==> [6/6] Iniciando serviços com auto-recuperação (restart: always)..."
(cd "$INSTALL_DIR" && $DOCKER_CMD compose $COMPOSE_PROFILE up -d --force-recreate)
(cd "$INSTALL_DIR" && $DOCKER_CMD compose ps)

echo ""
echo "======================================================================"
echo " TopRouter instalado e blindado no Ubuntu!"
echo " Painel Web:         ${PUBLIC_URL}"
echo " App do Motorista:   ${PUBLIC_URL}/Driver"
echo " Primeiro acesso:    usuário 'admin' / senha 'admin123'"
echo "                     (configure a integração em Configurações)"
if [[ -n "$DOMAIN" && "$NO_HTTPS" == "false" ]]; then
  echo " SSL/HTTPS:          Automático via Caddy (Let's Encrypt)"
  echo "                     Certifique-se de redirecionar portas 80 e ${HTTPS_PORT} no firewall."
fi
if [[ "$USE_OSRM" == "true" ]]; then
  echo " Motor OSRM Próprio: ativo na rede interna (zero exposição externa)"
fi
echo " Cópias de Segurança: automáticas diárias em /data/backups (14 dias)"
echo "======================================================================"