FROM data.forgejo.org/oci/debian:trixie
RUN apt update
RUN apt install libssl-dev ca-certificates -y
COPY target/x86_64-unknown-linux-gnu/release/forgejo-cli /usr/local/bin/forgejo-cli
RUN ln -s /usr/local/bin/forgejo-cli /usr/local/bin/fj
