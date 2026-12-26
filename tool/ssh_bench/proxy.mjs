// A TCP proxy that makes a local sshd look far away, and can lose the link without closing it.
//   node proxy.mjs <listen> <target> <rttMs> <controlPort>
// Control (HTTP): /stats {connections, open, toClient}, /reset, /hole (drop everything on the links open now, silently),
// /cut (RST every link).
import net from 'node:net';
import http from 'node:http';
const [listen, target, rtt, control] = process.argv.slice(2).map(Number);
let connections = 0, toClient = 0;
const links = new Set();
// Bytes arrive half a round trip late, in order.
const late = (link, from, to, count) => {
  from.on('data', (b) => {
    if (link.hole) return;
    if (count) toClient += b.length;
    setTimeout(() => link.hole || to.destroyed || to.write(b), rtt / 2);
  });
  from.on('end', () => setTimeout(() => link.hole || to.end(), rtt / 2));
  from.on('error', () => link.hole || to.destroy());
  from.on('close', () => { links.delete(link); if (!link.hole) setTimeout(() => to.destroy(), rtt / 2 + 5); });
};
net.createServer((c) => {
  connections++;
  const link = { c, hole: false };
  links.add(link);
  c.setNoDelay(true);
  c.pause();
  // The client's own SYN and SYN-ACK: loopback answers at once, so that round trip is paid here.
  setTimeout(() => {
    const s = net.connect(target, '127.0.0.1');
    s.setNoDelay(true);
    late(link, c, s, false);
    late(link, s, c, true);
    c.resume();
  }, rtt);
}).listen(listen, '127.0.0.1');
http.createServer((q, r) => {
  const open = links.size;
  if (q.url === '/reset') connections = toClient = 0;
  if (q.url === '/hole') for (const l of links) l.hole = true;
  if (q.url === '/cut') for (const l of links) l.c.resetAndDestroy();
  r.end(JSON.stringify({ connections, open, toClient }));
}).listen(control, '127.0.0.1');
