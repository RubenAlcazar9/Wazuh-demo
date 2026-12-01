# Servidor "víctima": Ubuntu con SSH, rsyslog y el agente de Wazuh.
FROM ubuntu:24.04

ARG WAZUH_VERSION=4.14.11
ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      openssh-server rsyslog iptables curl gnupg ca-certificates procps lsb-release \
 && curl -s https://packages.wazuh.com/key/GPG-KEY-WAZUH \
      | gpg --no-default-keyring --keyring gnupg-ring:/usr/share/keyrings/wazuh.gpg --import \
 && chmod 644 /usr/share/keyrings/wazuh.gpg \
 && echo "deb [signed-by=/usr/share/keyrings/wazuh.gpg] https://packages.wazuh.com/4.x/apt/ stable main" \
      > /etc/apt/sources.list.d/wazuh.list \
 && apt-get update \
 && apt-get install -y wazuh-agent=${WAZUH_VERSION}-1 \
 && rm -rf /var/lib/apt/lists/*

# rsyslog: formato clásico de fecha (el que entiende el decoder de sshd) y sin
# el módulo del kernel, que no existe dentro de un contenedor.
RUN sed -i '/imklog/s/^/#/' /etc/rsyslog.conf \
 && sed -i '1i $ActionFileDefaultTemplate RSYSLOG_TraditionalFileFormat' /etc/rsyslog.conf \
 && touch /var/log/auth.log && chown syslog:adm /var/log/auth.log

# SSH: aceptar contraseñas (lo que prueba el ataque de fuerza bruta)
RUN mkdir -p /run/sshd \
 && echo "PasswordAuthentication yes" > /etc/ssh/sshd_config.d/00-demo.conf

# Una "web" de ejemplo que el agente vigila en tiempo real
RUN mkdir -p /var/www/demo \
 && echo "<h1>Web de prueba</h1>" > /var/www/demo/index.html

# Configuración extra del agente: leer auth.log y vigilar /var/www/demo
COPY ossec-extra.conf /tmp/ossec-extra.conf
RUN cat /tmp/ossec-extra.conf >> /var/ossec/etc/ossec.conf && rm /tmp/ossec-extra.conf

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 22
ENTRYPOINT ["/entrypoint.sh"]
