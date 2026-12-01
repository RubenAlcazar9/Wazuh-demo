#!/bin/bash
# Arranca los servicios de la víctima y deja el contenedor vivo.
MANAGER="${WAZUH_MANAGER:-wazuh.manager}"

# Dirección del servidor Wazuh (nombre del servicio en Docker Compose)
sed -i "s|MANAGER_IP|${MANAGER}|" /var/ossec/etc/ossec.conf

# Restos de un arranque anterior (./demo.sh parar + arrancar)
rm -f /run/rsyslogd.pid /run/sshd.pid /var/ossec/var/run/*.pid

rsyslogd
ssh-keygen -A >/dev/null 2>&1
mkdir -p /run/sshd
/usr/sbin/sshd

# Espera a que el servidor de Wazuh acepte registros antes de arrancar el agente
for _ in $(seq 1 60); do
  if (echo > "/dev/tcp/${MANAGER}/1515") 2>/dev/null; then break; fi
  sleep 3
done

/var/ossec/bin/wazuh-control start

echo "Víctima lista: SSH en el puerto 22, agente de Wazuh arrancado."
exec tail -F /var/ossec/logs/ossec.log
