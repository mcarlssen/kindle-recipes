// A stand-in for Gmail's IMAP, with the kinds of mail that phones send. Run by run.sh.
import tls from 'node:tls';
import fs from 'node:fs';
const [, , dir] = process.argv;
const site = 'https://localhost:8443';
const b64 = (s) => Buffer.from(s).toString('base64').replace(/.{76}/g, '$&\r\n');
const mail = ({ from, auth, headers = '', type = 'text/plain; charset=utf-8', cte = '7bit', body }) => {
  const domain = from.split("@").pop().replace(">", "").toLowerCase();
  auth ??= `mx.google.com;\r\n       dkim=pass header.i=@${domain} header.s=x header.b=abc;\r\n       spf=pass (google.com: domain of x@${domain} designates 1.2.3.4 as permitted sender) smtp.mailfrom=x@${domain};\r\n       dmarc=pass (p=NONE sp=QUARANTINE dis=NONE) header.from=${domain}`;
  return `Delivered-To: slate@gmail.com\r\nReceived: by 10.0.0.1\r\n${auth ? `Authentication-Results: ${auth}\r\n` : ''}${headers}From: ${from}\r\nTo: slate@gmail.com\r\nMIME-Version: 1.0\r\nContent-Type: ${type}\r\nContent-Transfer-Encoding: ${cte}\r\n\r\n${body.replace(/\r?\n/g, '\r\n')}`;
};
const alt = (plain, html, enc = 'quoted-printable') => ({ type: 'multipart/alternative; boundary="b1=_x"', body:
  `--b1=_x\nContent-Type: text/plain; charset="UTF-8"\nContent-Transfer-Encoding: ${enc}\n\n${plain}\n--b1=_x\nContent-Type: text/html; charset="UTF-8"\nContent-Transfer-Encoding: ${enc}\n\n${html}\n--b1=_x--\n` });
const fails = 'mx.google.com;\r\n       spf=softfail smtp.mailfrom=x@evil.example;\r\n       dmarc=fail (p=NONE sp=QUARANTINE dis=NONE) header.from=gmail.com';
const forged = 'Authentication-Results: mx.google.com; dmarc=pass header.from=gmail.com\r\n';
const mails = {
  // Google's own notice, and a newsletter: never asked about.
  1: mail({ from: 'Google <no-reply@accounts.google.com>', body: 'Security alert' }),
  2: mail({ from: 'Deals <deals@shop.example>', headers: 'List-Unsubscribe: <https://shop.example/u>\r\n', body: 'Buy ' + site + '/pancakes' }),
  // Android share: subject from the page, link on its own.
  3: mail({ from: '"Ann, Mom" <Ann@gmail.com>', headers: 'Subject: =?UTF-8?Q?Pancakes_=E2=80=93_the_best?=\r\n', ...alt(`${site}/pancakes?utm_source=3Dshare&a=3D1\n\nSent from Outlook https://aka.ms/abc`, `<html><head><style>a{}</style></head><body><a href=3D"${site}/pancakes?utm_source=3Dshare&amp;a=3D1">Panc=\nakes</a></body></html>`) }),
  // iPhone share: HTML only in base64, link behind a tracking redirect, with a photo after it.
  4: mail({ from: 'Bob <bob@icloud.com>', headers: 'Subject: Dip\r\n', type: 'multipart/mixed;\r\n boundary=Apple-Mail-1', body: `--Apple-Mail-1\nContent-Type: text/html;\n\tcharset=utf-8\nContent-Transfer-Encoding: base64\n\n${b64(`<html><body><a href="${site}/dip-recipe/">Dip</a><br><div>Sent from my iPhone</div></body></html>`)}\n--Apple-Mail-1\nContent-Type: image/jpeg; name=a.jpg\nContent-Transfer-Encoding: base64\n\n${'A'.repeat(400000)}\n--Apple-Mail-1--\n` }),
  // A faked "Ann": Gmail's verdict is a fail, and the sender's own forged verdict sits below it.
  5: mail({ from: 'Ann <ann@gmail.com>', auth: fails, headers: forged + 'Subject: Fake\r\n', body: site + '/tracker-fake' }),
  // Forged words inside a comment and a quoted name.
  6: mail({ from: 'ann@gmail.com', auth: 'mx.google.com; spf=pass (google.com: domain of "x; dmarc=pass header.from=gmail.com"@evil.example) smtp.mailfrom="x; dmarc=pass header.from=gmail.com"@evil.example; dmarc=fail header.from=gmail.com', body: site + '/tracker-comment' }),
  7: mail({ from: '"ann@gmail.com" <eve@evil.example>', headers: 'Subject: Hi\r\n', body: site + '/tracker-stranger' }),
  8: mail({ from: 'Ann <ann@gmail.com>', auth: '', headers: forged.replace('mx.google.com', 'mx.evil.example'), body: site + '/tracker-none' }),
  // Ann types one out, and sends a page that can't be read, and one that points into the home network.
  9: mail({ from: 'Ann <ann@gmail.com>', headers: 'Subject: Gran=?UTF-8?B?4oCZ?=s soup\r\n', body: 'Ingredients\n2 cups water\n1 onion\nDirections\nBoil it.\n--\nAnn' }),
  10: mail({ from: 'Ann <ann@gmail.com>', headers: 'Subject: Salad\r\n', body: `Try this ${site}/blocked.` }),
  11: mail({ from: 'Ann <ann@gmail.com>', headers: 'Subject: Router\r\n', body: 'http://127.0.0.1:8080/pancakes' }),
};
// Photos: two pages in one mail with a small logo, a photo inside a nested part, an iPhone HEIC, a photo beside a typed recipe,
// something that only says it is a photo, and more than one check can hold.
const phone = (n, size) => Buffer.concat([fs.readFileSync(`${dir}/photo.jpg`), Buffer.alloc(size, `page${n}-`)]);
const wrap = (b) => b.toString('base64').replace(/.{76}/g, '$&\r\n');
const leaf = (type, name, data) => `("${type.split('/')[0].toUpperCase()}" "${type.split('/')[1].toUpperCase()}" ("NAME" "${name}") NIL NIL "BASE64" ${data.length} NIL ("ATTACHMENT" ("FILENAME" "${name}")) NIL)`;
const words = '("TEXT" "PLAIN" ("CHARSET" "UTF-8") NIL NIL "7BIT" 2 1 NIL NIL NIL)';
const photos = {};
const photoMail = (uid, subject, body, parts, nested) => {
  const files = parts.map(([type, name, data]) => [type, name, wrap(data)]);
  const inner = `${words}${files.map((f) => leaf(...f)).join('')} "MIXED" ("BOUNDARY" "z") NIL NIL`;
  photos[uid] = { structure: nested ? `((${inner}) "RELATED" ("BOUNDARY" "y") NIL NIL)` : `(${inner})`, parts: {} };
  files.forEach((f, i) => (photos[uid].parts[`${nested ? '1.' : ''}${i + 2}`] = f[2]));
  mails[uid] = mail({ from: 'Ann <ann@gmail.com>', headers: `Subject: ${subject}\r\n`, type: 'multipart/mixed; boundary=z', body: `--z\nContent-Type: text/plain\n\n${body}\n--z--\n` });
};
if (process.argv[3] === 'photos') {
  for (const uid of Object.keys(mails)) delete mails[uid];
  photoMail(21, 'Two pages', '', [['image/jpeg', 'IMG (1) \\"a\\".jpg', phone(1, 900000)], ['image/png', 'logo.png', Buffer.alloc(900, 1)], ['application/octet-stream', 'b.jpg', phone(2, 300001)]]);
  photoMail(22, 'Card', '', [['image/heic', 'IMG.HEIC', Buffer.concat([Buffer.from('\0\0\0\x18ftypheic\0\0\0\0'), Buffer.alloc(50000, 'card-')])]], true);
  photoMail(23, 'Typed', 'Ingredients\n1 egg\nDirections\nBoil.', [['image/jpeg', 'egg.jpg', phone(3, 40000)]]);
  photoMail(24, 'Not a photo', '', [['image/jpeg', 'x.jpg', Buffer.alloc(60000, 'MZ')]]);
  photoMail(20, 'Big one', '', [['image/jpeg', 'big.jpg', phone(4, 9000000)]]);
  photoMail(19, 'Big two', '', [['image/jpeg', 'big.jpg', phone(5, 9000000)]]);
}
const uids = Object.keys(mails).map(Number);
const log = [];
tls.createServer({ key: fs.readFileSync(`${dir}/server.key`), cert: fs.readFileSync(`${dir}/server.crt`) }, (s) => {
  s.on('error', () => {});
  s.write('* OK Gimap ready\r\n');
  let user = false, buffer = '';
  s.on('data', (d) => {
    buffer += d;
    let i;
    while ((i = buffer.indexOf('\r\n')) >= 0) {
      const line = buffer.slice(0, i); buffer = buffer.slice(i + 2);
      const [tag, ...rest] = line.split(' '), cmd = rest.join(' ');
      log.push(cmd.replace(/^LOGIN.*/, 'LOGIN'));
      fs.writeFileSync(`${dir}/imap${process.argv[3] ?? ''}.log`, log.join('\n'));
      if (cmd.startsWith('LOGIN')) {
        user = cmd === 'LOGIN "slate@gmail.com" "abcdefghijklmnop"';
        s.write(user ? `* CAPABILITY IMAP4rev1\r\n${tag} OK done\r\n` : `${tag} NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)\r\n`);
      } else if (cmd === 'LOGOUT') { s.write(`* BYE\r\n${tag} OK bye\r\n`); s.end(); }
      else if (!user) s.write(`${tag} BAD\r\n`);
      else if (cmd === 'EXAMINE "INBOX"') s.write(`* ${uids.length} EXISTS\r\n* OK [UIDVALIDITY 7] ok\r\n${tag} OK [READ-ONLY] INBOX\r\n`);
      else if (cmd === 'UID SEARCH ALL') s.write(`* SEARCH ${uids.join(' ')}\r\n${tag} OK\r\n`);
      else {
        const shape = /^UID FETCH (\d+) \(UID BODYSTRUCTURE\)$/.exec(cmd);
        if (shape) {
          s.write(`* ${shape[1]} FETCH (UID ${shape[1]} BODYSTRUCTURE ${photos[shape[1]]?.structure ?? words})\r\n${tag} OK\r\n`);
          continue;
        }
        const m = /^UID FETCH (\d+) \(UID BODY\.PEEK\[(HEADER|[\d.]+)?\]<(\d+)\.(\d+)>\)$/.exec(cmd);
        if (!m) { s.write(`${tag} BAD unknown\r\n`); continue; }
        let raw = m[2] && m[2] !== 'HEADER' ? photos[m[1]].parts[m[2]] : mails[m[1]]; if (m[2] === 'HEADER') raw = raw.slice(0, raw.indexOf('\r\n\r\n') + 4);
        raw = Buffer.from(raw).subarray(+m[3], +m[3] + +m[4]);
        s.write(Buffer.concat([Buffer.from(`* ${m[1]} FETCH (UID ${m[1]} BODY[${m[2] ?? ''}]<${m[3]}> {${raw.length}}\r\n`), raw, Buffer.from(`)\r\n${tag} OK\r\n`)]));
      }
    }
  });
}).listen(process.argv[3] ? 8994 : 8993, () => console.log('ready'));
