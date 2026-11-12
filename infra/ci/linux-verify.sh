#!/usr/bin/env bash
set -euo pipefail
printf 'CI uid: %s; groups: %s\n' "$(id -u)" "$(id -Gn)"
awk '/^(NoNewPrivs|CapBnd):/' /proc/self/status
[[ $(id -u) != 0 ]]
[[ ! -e /opt/leafhour && ! -e /etc/leafhour && ! -e /etc/leafhour-tunnel ]]
[[ ! -e /var/lib/leafhour && ! -r /root && ! -e /run/docker.sock ]]
[[ ! -e /etc/shadow && ! -e /etc/ssh && ! -e /etc/x-ui ]]
[[ ! -w /usr && ! -w /opt/leafhour-ci ]]
if command -v sudo >/dev/null 2>&1; then ! sudo -n true 2>/dev/null; fi
touch "$HOME/can-write-ci-home"
if touch /usr/cannot-write-rootfs 2>/dev/null; then exit 1; fi
echo 'Filesystem isolation: production paths absent; immutable tools; CI home writable.'
node --input-type=module <<'JS'
import http from 'node:http';
import net from 'node:net';
const server=http.createServer((_req,res)=>res.end('isolated-ci-loopback'));
await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
const address=server.address();
if(await (await fetch(`http://127.0.0.1:${address.port}`)).text()!=='isolated-ci-loopback')throw Error('CI loopback unavailable');
await new Promise(resolve=>server.close(resolve));
if(!process.env.LEAFHOUR_CI_HOST_ADDRESS)throw Error('Host-address positive control is not configured');
for(const [host,port] of [['127.0.0.1',18331],['10.0.2.2',18331],[process.env.LEAFHOUR_CI_HOST_ADDRESS,443]]){
  const reachable=await new Promise(resolve=>{
    const socket=net.connect({host,port});
    socket.setTimeout(1000);
    socket.once('connect',()=>{socket.destroy();resolve(true);});
    socket.once('error',()=>resolve(false));
    socket.once('timeout',()=>{socket.destroy();resolve(false);});
  });
  if(reachable)throw Error('Host production health is reachable from CI');
}
console.log('CI own loopback works; host loopback, gateway and host address remain blocked.');
JS
curl -fsS --connect-timeout 10 --max-time 20 https://api.github.com/zen >/dev/null
echo 'Public HTTPS egress works through isolated CI networking.'
node --version
go version
git --version
python3 --version
cache_python="$AGENT_TOOLSDIRECTORY/Python/3.12.16/x64"
LD_LIBRARY_PATH="$cache_python/lib" "$cache_python/bin/python" -c 'import ssl,sqlite3,ctypes,lzma,bz2,venv; print("Python 3.12 cache imports passed.")'
python3 -m venv "$HOME/venv"
"$HOME/venv/bin/python" -m pip --version
pg_config --version
for tool in initdb pg_ctl psql; do test -x "$(pg_config --bindir)/$tool"; done
pgbin=$(pg_config --bindir)
"$pgbin/initdb" -D "$HOME/postgres" -A trust --no-locale > "$HOME/initdb.log"
"$pgbin/pg_ctl" -D "$HOME/postgres" -l "$HOME/postgres.log" -o "-c listen_addresses='' -k $HOME" start
"$pgbin/psql" -h "$HOME" -d postgres -Atc 'select 1'
"$pgbin/pg_ctl" -D "$HOME/postgres" -m fast stop
docker info --format '{{.Host.Security.Rootless}}'
[[ $(docker info --format '{{.Host.Security.Rootless}}') == true ]]
docker run --rm --network none --platform linux/amd64 \
  --read-only --tmpfs /tmp:rw,exec,nosuid,size=256m \
  --entrypoint /var/lang/bin/node \
  --mount "type=bind,source=$HOME,target=/workspace,readonly" \
  public.ecr.aws/lambda/nodejs:24@sha256:9a096eb2cb6fa96419b5742e1b4a64b6bf7d3aa954beb92461a2a3e072061497 \
  -e 'const fs=require("fs");let denied=false;try{fs.writeFileSync("/workspace/cannot-write","x")}catch(e){denied=e.code==="EROFS"||e.code==="EACCES"}if(!denied)throw Error("workspace writable");fs.writeFileSync("/tmp/ok","x");if(fs.existsSync("/opt/leafhour"))throw Error("production visible");console.log(JSON.stringify({node:process.version,workspaceReadOnly:denied,tmpWritable:true,network:fs.readFileSync("/proc/net/route","utf8").trim().split("\n").length===1}));'
echo 'Linux isolated CI capability checks passed.'
if [[ ${LEAFHOUR_CI_VERIFY_SOURCE:-0} == 1 ]]; then
  exec /opt/leafhour-ci/bin/linux-fixtures.sh
fi
