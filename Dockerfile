# Imagen base ligera de nginx
FROM nginx:alpine

# Metadatos
LABEL maintainer="diseno-estrellas" \
      description="Dashboard de análisis de discrepancias entre Tabla Excel, eventos_app y ventas" \
      version="1.0.0"

# Eliminar la configuración por defecto de nginx
RUN rm /etc/nginx/conf.d/default.conf

# Copiar nuestra configuración personalizada
COPY nginx.conf /etc/nginx/conf.d/default.conf

# Copiar los assets del dashboard al directorio que sirve nginx
COPY dashboard/ /usr/share/nginx/html/

# Exponer el puerto estándar (EasyPanel/Traefik lo mapea)
EXPOSE 80

# nginx se inicia automáticamente con la imagen base
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget --quiet --tries=1 --spider http://localhost/ || exit 1

CMD ["nginx", "-g", "daemon off;"]