# TopRouter — Instalador Ubuntu (Pacote Criptografado)

Este repositório contém o pacote de distribuição criptografado (`AES-256-CBC` + `PBKDF2`) do **TopRouter** com motor **OSRM** próprio em Docker.
A senha de instalação é solicitada durante a execução.

## Instalação no Ubuntu Server (com HTTPS automático para WAN)

```bash
git clone https://github.com/andreypiekas/TopRouterOSRMUSER.git
cd TopRouterOSRMUSER
chmod +x install.sh
./install.sh --dominio epros.piekas.com
```

> **Firewall / Roteador:** redirecione as portas **80** e **443** (TCP) para o IP do servidor Ubuntu para emissão e renovação automática do certificado SSL (Let's Encrypt). O TopRouter e o OSRM ficam isolados na rede interna do Docker, sem exposição direta.

### Opções disponíveis
- **HTTPS em porta customizada:** `./install.sh --dominio epros.piekas.com --porta-https 8443`
- **Apenas HTTP (uso interno em LAN):** `./install.sh --sem-https --porta 5000`
- **Mapa do Brasil inteiro** *(recomendado 8 GB+ RAM)*: `./install.sh --dominio epros.piekas.com --brasil`
- **Sem OSRM local (usa OSRM público):** `./install.sh --dominio epros.piekas.com --sem-osrm`

### Proteções incluídas
- **TLS / HTTPS automático (Caddy + Let's Encrypt)** com renovação automática e HSTS.
- **Proteção contra força bruta** (Rate Limiting por IP no login e na API).
- **Cabeçalhos de segurança** (`X-Frame-Options`, `X-Content-Type-Options`, `Permissions-Policy`, cookies `HttpOnly` + `Secure`).
- **Chave JWT única** gerada automaticamente por instalação e **Swagger bloqueado sem login em produção**.
- **Alta disponibilidade:** `HEALTHCHECK` a cada 30s + `restart: always` + **cópias de segurança diárias automáticas** do SQLite (retenção de 14 dias).

### Primeiro acesso
1. Acesse `https://epros.piekas.com`
2. Entre com o administrador inicial: **`admin`** / **`admin123`**
3. Abra **Configurações → Integração & Motor** para informar o endereço da API, credenciais e filiais.
4. O aplicativo dos motoristas fica em `https://epros.piekas.com/Driver` (com GPS e câmera liberados pelo HTTPS).