# "Atacante": un cliente SSH que prueba contraseñas sin parar.
FROM alpine:3.20
RUN apk add --no-cache openssh-client sshpass bash
COPY ataque.sh /ataque.sh
RUN chmod +x /ataque.sh
ENTRYPOINT ["/ataque.sh"]
