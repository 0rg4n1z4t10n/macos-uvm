# uv and Go asking Apple's certificate services, which come as a layer (the control channel stream's recipe "runner").
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare python go git && services runner || exit 1
[ -s python.img ] && [ -s go.img ] || round again git basics python go
SVC="trustd and securityd, without SSL_CERT_FILE" WITHOUT=SSL_CERT_FILE round certs git basics python go svc
summary
