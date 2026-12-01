# Wazuh Demo: laboratorio de detección y respuesta en Docker

Laboratorio reproducible que despliega **Wazuh** (SIEM/XDR de código abierto) en un único equipo con Docker y muestra, de extremo a extremo, cómo un evento de seguridad se convierte en una alerta y en una respuesta automática.

Con un solo comando se levanta un servidor Wazuh completo, un servidor monitorizado por un agente y un atacante que lanza un ataque de fuerza bruta SSH. Wazuh lo detecta, genera la alerta y bloquea la IP atacante en el firewall de la víctima.

## Qué demuestra

- **Detección de fuerza bruta SSH**: correlación de intentos fallidos (reglas 5710 → 5712) y mapeo a MITRE ATT&CK *T1110 Brute Force*.
- **Respuesta automática (Active Response)**: bloqueo de la IP atacante con `iptables` durante 10 minutos mediante `firewall-drop`.
- **Monitorización de integridad de ficheros (FIM)** en tiempo real, con el contenido modificado incluido en la alerta.
- **Inventario y evaluación de configuración (SCA, benchmarks CIS)** del equipo monitorizado.

## Arquitectura

```mermaid
flowchart LR
    A[atacante<br/>sshpass] -- fuerza bruta SSH --> V
    subgraph V[victima · Ubuntu 24.04]
        S[sshd + rsyslog] --> L["/var/log/auth.log"]
        L --> AG[agente Wazuh]
        F["/var/www/demo"] -. FIM .-> AG
        AG -. firewall-drop .-> IP[iptables]
    end
    AG -- eventos :1514 --> M[wazuh.manager<br/>decoders + reglas]
    M -- active response --> AG
    M -- alertas --> I[wazuh.indexer<br/>OpenSearch]
    I --> D[wazuh.dashboard<br/>https://localhost]
```

| Contenedor | Función |
|---|---|
| `wazuh.manager` | Recibe los eventos de los agentes, los decodifica, aplica las reglas y ordena las respuestas. |
| `wazuh.indexer` | Almacena e indexa alertas y eventos (basado en OpenSearch). |
| `wazuh.dashboard` | Interfaz web para consultar alertas, agentes y módulos. |
| `victima` | Ubuntu 24.04 con OpenSSH, rsyslog y el agente de Wazuh. |
| `atacante` | Alpine con un script de fuerza bruta SSH. Solo se ejecuta bajo demanda. |

Los tres componentes centrales se obtienen del [despliegue oficial de Wazuh para Docker](https://documentation.wazuh.com/current/deployment-options/docker/wazuh-container.html) (v4.14.11). Este repositorio añade la víctima, el atacante, la configuración de respuesta automática y los ajustes para que el laboratorio sea ligero.

## Requisitos

- Linux con Docker Engine y Docker Compose v2.
- 4 núcleos y 8 GB de RAM.
- Unos 10 GB de disco libre en la partición donde Docker guarda sus datos (ver [Espacio en disco](#espacio-en-disco)).
- Puertos libres: 443, 1514, 1515, 9200 y 55000.

En Ubuntu/Debian:

```bash
sudo apt install -y docker.io docker-compose-v2 git
```

## Inicio rápido

```bash
git clone https://github.com/RubenAlcazar9/Wazuh-demo.git
cd Wazuh-demo
./demo.sh instalar
```

La primera instalación tarda entre 10 y 15 minutos (descarga de imágenes y generación de certificados). Al terminar:

- Dashboard: **https://localhost**. El certificado es autofirmado: en el aviso del navegador, *Avanzado → Aceptar el riesgo y continuar*.
- Usuario: `admin`
- Contraseña: `SecretPassword`

El agente `victima` aparece como **Active** en la página de inicio (*Agents summary*) en uno o dos minutos.

## Comandos

| Comando | Descripción |
|---|---|
| `./demo.sh instalar` | Descarga el despliegue oficial, genera certificados, aplica la configuración y arranca todo. |
| `./demo.sh arrancar` | Arranca un entorno ya instalado. |
| `./demo.sh parar` | Detiene los contenedores sin borrar datos. |
| `./demo.sh estado` | Muestra los contenedores y los agentes registrados. |
| `./demo.sh ataque` | Lanza la fuerza bruta SSH contra la víctima. |
| `./demo.sh desbloquear` | Elimina las reglas de bloqueo para repetir el ataque. |
| `./demo.sh fichero` | Modifica y crea ficheros en el directorio vigilado. |
| `./demo.sh logs` | Muestra las últimas líneas de `auth.log` de la víctima. |
| `./demo.sh borrar` | Elimina contenedores, volúmenes e imágenes. |

## Escenarios

### 1. Fuerza bruta SSH con bloqueo automático

```bash
./demo.sh ataque
```

El atacante prueba contraseñas con un usuario inexistente (`badguy`). El script muestra cada intento fallido y, en cuanto la víctima deja de responder, avisa de que su IP ha sido bloqueada:

```
Intento  1: contraseña "123456" ... fallo
Intento  2: contraseña "password" ... fallo
...
>>> ¡BLOQUEADO! La víctima ya no responde tras N intentos.
>>> Wazuh detectó la fuerza bruta y Active Response bloqueó esta IP.
```

**Alerta generada** (*Threat Hunting → Events*, consulta `rule.id:5712`):

| agent.name | rule.description | rule.level | rule.id |
|---|---|---|---|
| victima | sshd: brute force trying to get access to the system. Non existent user. | 10 | 5712 |

Con la consulta `rule.id:(5710 OR 5712)` se ven también los intentos individuales que la regla de correlación ha agrupado. Al abrir la alerta se muestran la IP de origen (`data.srcip`) y la técnica MITRE asociada.

**Respuesta aplicada** en la víctima:

```bash
cd wazuh-docker/single-node
sudo docker compose exec victima iptables -L INPUT -n
```

```
Chain INPUT (policy ACCEPT)
target     prot opt source               destination
DROP       0    --  172.20.0.6           0.0.0.0/0
```

La IP del atacante queda bloqueada 600 segundos. Para repetir el escenario antes de que expire: `./demo.sh desbloquear`.

### 2. Integridad de ficheros

```bash
./demo.sh fichero
```

Simula que un atacante modifica una página web y sube un fichero sospechoso a `/var/www/demo`, un directorio que el agente vigila en tiempo real.

**Alertas generadas** (*File Integrity Monitoring → Events*):

| agent.name | syscheck.path | syscheck.event | rule.description | rule.level | rule.id |
|---|---|---|---|---|---|
| victima | /var/www/demo/shell.php | added | File added to the system. | 5 | 554 |
| victima | /var/www/demo/index.html | modified | Integrity checksum changed. | 7 | 550 |

La alerta de modificación incluye en `syscheck.diff` la línea exacta que se ha añadido al fichero, gracias a la opción `report_changes`.

### 3. Prueba de reglas

En **Server management → Ruleset Test**, pegar la línea de [`demo/linea-de-ejemplo.log`](demo/linea-de-ejemplo.log):

```
Dec  1 10:15:01 victima sshd[1234]: Invalid user badguy from 172.18.0.9 port 50522
```

La herramienta muestra las tres fases del análisis: la predecodificación (fecha, host y programa), el decoder `sshd` con los campos extraídos (usuario e IP de origen) y la regla que coincide.

### 4. Otros módulos

Desde *Explore agent → victima* se pueden consultar también:

- **Inventory (IT Hygiene)**: paquetes instalados, puertos abiertos, procesos e interfaces de red.
- **Configuration Assessment**: resultado de la política CIS para Ubuntu, con la puntuación y cada comprobación superada o fallida.

## Cómo funciona

1. **Recolección.** `sshd` registra cada intento en syslog; rsyslog lo escribe en `/var/log/auth.log` con formato clásico de fecha. El agente lee ese fichero (bloque `<localfile>` en [`ossec-extra.conf`](demo/victima/ossec-extra.conf)) y envía los eventos cifrados al manager por el puerto 1514.
2. **Decodificación.** El decoder `sshd` extrae el usuario y la IP de origen de cada línea.
3. **Reglas.** Cada `Invalid user` dispara la regla 5710. La regla 5712 correlaciona varios 5710 desde la misma IP dentro de una ventana de tiempo y genera una alerta de nivel 10.
4. **Respuesta.** El bloque de [`active-response.xml`](demo/active-response.xml), que el script inserta en la configuración del manager, asocia las reglas 5712 y 5720 al comando `firewall-drop`. El manager ordena al agente ejecutarlo; el agente añade una regla `DROP` en `iptables` para la IP atacante y la retira a los 600 segundos. Para poder modificar el firewall dentro de un contenedor, `victima` se ejecuta con la capacidad `NET_ADMIN`.
5. **Integridad de ficheros.** El bloque `<syscheck>` de la víctima vigila `/var/www/demo` con `realtime="yes"` (inotify) y `report_changes="yes"`, de modo que cada cambio genera una alerta inmediata con el diff del contenido.
6. **Almacenamiento y visualización.** Las alertas se indexan en `wazuh.indexer` y se consultan desde el dashboard.

### Integración con el despliegue oficial

`./demo.sh instalar` clona el repositorio oficial `wazuh-docker` en la versión fijada y, sin tocar sus ficheros de Compose:

- inserta el bloque de Active Response en `config/wazuh_cluster/wazuh_manager.conf`;
- desactiva el detector de vulnerabilidades en ese mismo fichero (ver [Espacio en disco](#espacio-en-disco));
- copia [`docker-compose.override.yml`](demo/docker-compose.override.yml), que Docker Compose carga automáticamente y que añade `victima` y `atacante` a la misma red que el manager. El atacante usa un *profile* de Compose para no arrancar con el resto.

## Espacio en disco

- **Imágenes de Docker**: unos 8 GB (manager, indexer, dashboard y la víctima).
- **Detector de vulnerabilidades**: se desactiva durante la instalación porque su base de datos de CVE ocupa unos 9 GB dentro del volumen `wazuh_queue` del manager. Si el disco se llena durante su descarga, los contenedores entran en un bucle de reinicios. Para activarlo, cambiar `<enabled>no</enabled>` por `yes` en el bloque `<vulnerability-detection>` de `wazuh-docker/single-node/config/wazuh_cluster/wazuh_manager.conf` y reiniciar el manager.
- **Persistencia**: `./demo.sh parar` y `./demo.sh arrancar` conservan todos los datos. `docker compose down` sin `-v` también los conserva. `./demo.sh borrar` (que ejecuta `down -v`) los elimina por completo.
- **Partición del sistema pequeña**: si `/` tiene poco espacio, conviene que Docker guarde sus datos en otra partición, cambiando `data-root` en `/etc/docker/daemon.json`. Con Docker instalado como snap, que no puede acceder a rutas arbitrarias, se puede montar otra partición sobre `/var/snap/docker/common/var-lib-docker` mediante un *bind mount* en `/etc/fstab`.

## Estructura

```
demo.sh                           Script de gestión del laboratorio
demo/active-response.xml          Configuración de respuesta automática para el manager
demo/docker-compose.override.yml  Servicios victima y atacante
demo/victima/Dockerfile           Imagen de la víctima: SSH, rsyslog y agente de Wazuh
demo/victima/entrypoint.sh        Arranque de servicios en la víctima
demo/victima/ossec-extra.conf     Configuración extra del agente (auth.log y FIM)
demo/atacante/Dockerfile          Imagen del atacante
demo/atacante/ataque.sh           Script de fuerza bruta SSH
demo/linea-de-ejemplo.log         Línea de log para Ruleset Test
```

## Solución de problemas

| Síntoma | Solución |
|---|---|
| `permission denied` al usar Docker | El script recurre a `sudo` automáticamente. Para evitarlo: `sudo usermod -aG docker $USER` y reiniciar la sesión. |
| El dashboard no carga | El indexador tarda 1-3 minutos en arrancar. Comprobar con `./demo.sh estado`. |
| El indexador se reinicia en bucle | Falta `vm.max_map_count`: `sudo sysctl -w vm.max_map_count=262144` y `./demo.sh arrancar`. |
| Los contenedores se reinician en bucle y el disco está lleno | Liberar espacio (ver [Espacio en disco](#espacio-en-disco)) y comprobar que el detector de vulnerabilidades está desactivado. |
| El puerto 443 está ocupado | Detener el servicio que lo use antes de arrancar. |
| El agente `victima` no aparece | Esperar 2 minutos. Si persiste: `cd wazuh-docker/single-node && sudo docker compose restart victima`. |
| El ataque no provoca el bloqueo | Comprobar que llegan alertas `rule.id:5710`. Puede que la IP ya esté bloqueada de una ejecución anterior: `./demo.sh desbloquear` y repetir. |

## Aviso

Entorno de laboratorio: usa las credenciales por defecto de Wazuh y una víctima con autenticación SSH por contraseña. No debe exponerse a Internet ni usarse en producción.
