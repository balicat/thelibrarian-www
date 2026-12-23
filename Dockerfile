FROM nginx:alpine
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY security_headers.conf /etc/nginx/security_headers.conf
COPY index.html og.png icon-224.png favicon-32.png favicon-64.png apple-touch-icon.png robots.txt llms.txt /usr/share/nginx/html/
COPY forming /usr/share/nginx/html/forming
COPY contact /usr/share/nginx/html/contact
COPY data /usr/share/nginx/html/data
