#!/bin/zsh
# OpenAsyMacDB against real servers (Docker): PostgreSQL 16, MySQL 8.4 (caching_sha2_password), MariaDB 11 and an
# OpenSSH server for the SSH tunnel. The containers and the network are removed at the end, the images too unless
# KEEP_IMAGES=1.
# Usage: tools/db-test.sh
set -e
KIT=${0:A:h:h}
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
NET=oa-test-$$
PW=oatest-Pass1
IMAGES=(postgres:16 mysql:8.4 mariadb:11 linuxserver/openssh-server:latest)
cleanup() {
  docker rm -f oa-pg-$$ oa-my-$$ oa-ma-$$ oa-ssh-$$ >/dev/null 2>&1 || true
  docker network rm $NET >/dev/null 2>&1 || true
  [[ -z $KEEP_IMAGES ]] && docker rmi ${IMAGES[@]} >/dev/null 2>&1 || true
}
trap cleanup EXIT
docker network create $NET >/dev/null
docker run -d --name oa-pg-$$ --network $NET -e POSTGRES_PASSWORD=$PW -p 127.0.0.1:55432:5432 postgres:16 >/dev/null
docker run -d --name oa-my-$$ --network $NET -e MYSQL_ROOT_PASSWORD=$PW -e MYSQL_DATABASE=oa -p 127.0.0.1:53306:3306 mysql:8.4 >/dev/null
docker run -d --name oa-ma-$$ --network $NET -e MARIADB_ROOT_PASSWORD=$PW -e MARIADB_DATABASE=oa -p 127.0.0.1:53307:3306 mariadb:11 >/dev/null
docker run -d --name oa-ssh-$$ --network $NET -e PASSWORD_ACCESS=true -e USER_NAME=oa -e USER_PASSWORD=$PW \
  -e DOCKER_MODS=linuxserver/mods:openssh-server-ssh-tunnel -p 127.0.0.1:52222:2222 linuxserver/openssh-server:latest >/dev/null
echo "== starting the servers"
for i in {1..90}; do
  docker exec oa-pg-$$ pg_isready -U postgres >/dev/null 2>&1 && \
  docker exec oa-my-$$ mysqladmin ping -uroot -p$PW --silent >/dev/null 2>&1 && \
  docker exec oa-ma-$$ mariadb-admin ping -uroot -p$PW --silent >/dev/null 2>&1 && \
  docker exec oa-ssh-$$ sh -c 'ss -ltn 2>/dev/null | grep -q 2222 || netstat -ltn 2>/dev/null | grep -q 2222' && break
  sleep 2
done
sleep 4
# A caching_sha2_password user (full authentication without TLS)
docker exec oa-my-$$ mysql -uroot -p$PW -e "CREATE USER 'sha2'@'%' IDENTIFIED WITH caching_sha2_password BY '$PW'; GRANT ALL ON oa.* TO 'sha2'@'%';" 2>/dev/null
docker exec oa-ma-$$ mariadb -uroot -p$PW -e "INSTALL SONAME 'auth_ed25519'; CREATE USER 'ed'@'%' IDENTIFIED VIA ed25519 USING PASSWORD('$PW'); GRANT ALL ON oa.* TO 'ed'@'%';" 2>/dev/null || true
echo "== swift test (OpenAsyMacDBTests)"
cd $KIT
OA_DB_PG="127.0.0.1:55432:postgres:$PW:postgres" OA_DB_MYSQL="127.0.0.1:53306:root:$PW:oa" OA_DB_MARIADB="127.0.0.1:53307:root:$PW:oa" \
OA_DB_MYSQL_SHA2="127.0.0.1:53306:sha2:$PW:oa" OA_DB_MARIADB_ED25519="127.0.0.1:53307:ed:$PW:oa" OA_DB_SSH="127.0.0.1:52222:oa:$PW:oa-pg-$$:5432" OA_DB_MYSQL_VIA_SSH="oa-my-$$:3306" \
  swift test --filter OpenAsyMacDBTests 2>&1 | grep -E "error:|failed|passed \(|skipped \(|Executed .* tests|ed25519" | grep -v "^Test Suite"
