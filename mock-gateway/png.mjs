import zlib from 'node:zlib';

const CRC_TABLE = new Uint32Array(256);
for (let n = 0; n < 256; n++) {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  CRC_TABLE[n] = c >>> 0;
}

export function crc32(buf) {
  let c = 0xffffffff;
  for (const byte of buf) c = CRC_TABLE[(c ^ byte) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

export function pngChunk(type, data) {
  const typeBuf = Buffer.from(type, 'ascii');
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(Buffer.concat([typeBuf, data])));
  return Buffer.concat([len, typeBuf, data, crc]);
}

/** An 8-bit PNG from filtered scanlines `raw` (each row starts with its filter byte). colorType: 0 gray, 2 RGB, 6 RGBA. */
export function encodePng(width, height, colorType, raw, deflateOptions) {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8;
  ihdr[9] = colorType;
  return Buffer.concat([
    Buffer.from('89504e470d0a1a0a', 'hex'),
    pngChunk('IHDR', ihdr),
    pngChunk('IDAT', zlib.deflateSync(raw, deflateOptions)),
    pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

/**
 * Adds a C2PA-style `caBX` chunk right after IHDR, as AI image generators (OpenAI's gpt-image) stamp their PNGs:
 * the manifest's `c2pa.icon` is an SVG logo a few hundred bytes in, so the file contains `<svg` but is a PNG.
 */
export function withContentCredentials(png) {
  const ihdrEnd = 8 + 4 + 4 + 13 + 4;
  const svg = '<svg width="64" height="64" viewBox="0 0 64 64" fill="none" xmlns="http://www.w3.org/2000/svg"><circle cx="32" cy="32" r="28" fill="#1A1C26"/></svg>';
  const payload = Buffer.concat([
    Buffer.from('jumb', 'ascii'), Buffer.from([0, 0, 0, 0x3b]), Buffer.from('jumdc2pa.icon', 'ascii'),
    Buffer.from([0, 0, 0, 0, 0x17]), Buffer.from('bfdb\0image/svg+xml', 'ascii'),
    Buffer.from([0, 0, 0, 0, 0x09]), Buffer.from(`bidb${svg}`, 'utf8'),
  ]);
  return Buffer.concat([png.subarray(0, ihdrEnd), pngChunk('caBX', payload), png.subarray(ihdrEnd)]);
}
