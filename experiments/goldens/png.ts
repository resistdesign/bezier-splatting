import assert from 'node:assert/strict';
import {readFileSync, writeFileSync} from 'node:fs';
import {crc32, inflateSync} from 'node:zlib';
import {deflate} from 'pako';
import type {Framebuffer} from './types.ts';

const signature = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const headerFlags = Buffer.from([8, 2, 0, 0, 0]); // RGB8, no interlace
const maxPixels = 16_777_216;

function chunk(kind: string, data: Uint8Array): Buffer {
  const bytes = Buffer.alloc(12 + data.length);
  bytes.writeUInt32BE(data.length);
  bytes.write(kind, 4, 'ascii');
  bytes.set(data, 8);
  bytes.writeUInt32BE(crc32(bytes.subarray(4, -4)), bytes.length - 4);
  return bytes;
}

export function writePng(path: string, [width, height]: Framebuffer, rgba: Uint8Array): void {
  assert.equal(rgba.length, width * height * 4, 'Invalid RGBA readback size');
  const stride = width * 3 + 1;
  const scanlines = Buffer.alloc(stride * height);
  // GL readback starts at the bottom edge. PNG scanlines start at the top.
  for (let y = 0; y < height; y++) {
    let source = (height - 1 - y) * width * 4;
    let destination = y * stride + 1;
    for (let x = 0; x < width; x++, source += 4, destination += 3) {
      scanlines[destination] = rgba[source];
      scanlines[destination + 1] = rgba[source + 1];
      scanlines[destination + 2] = rgba[source + 2];
    }
  }
  const header = Buffer.alloc(13);
  header.writeUInt32BE(width);
  header.writeUInt32BE(height, 4);
  header.set(headerFlags, 8);
  writeFileSync(path, Buffer.concat([
    // Use classic zlib's bitstream so the archive's PNG hashes are reproducible.
    signature, chunk('IHDR', header), chunk('IDAT', deflate(scanlines, {level: 9})),
    chunk('IEND', Buffer.alloc(0)),
  ]));
}

function readPng(path: string): {size: Framebuffer; rgb: Buffer} {
  const bytes = readFileSync(path);
  assert(bytes.subarray(0, 8).equals(signature), path + ': invalid PNG signature');
  let size: Framebuffer | undefined;
  let end = false;
  const compressed: Buffer[] = [];
  for (let offset = 8; offset + 12 <= bytes.length;) {
    const length = bytes.readUInt32BE(offset);
    const next = offset + 12 + length;
    assert(next <= bytes.length, path + ': truncated chunk');
    const kind = bytes.toString('ascii', offset + 4, offset + 8);
    assert.equal(crc32(bytes.subarray(offset + 4, next - 4)), bytes.readUInt32BE(next - 4),
      path + ': invalid ' + kind + ' checksum');
    const data = bytes.subarray(offset + 8, next - 4);
    if (kind === 'IHDR') {
      assert(!size && offset === 8 && data.length === 13 && data.subarray(8).equals(headerFlags),
        path + ': expected a non-interlaced RGB8 PNG');
      size = [data.readUInt32BE(0), data.readUInt32BE(4)];
      assert(size[0] > 0 && size[1] > 0 && size[0] * size[1] <= maxPixels, path + ': invalid dimensions');
    }
    if (kind === 'IDAT') compressed.push(data);
    if (kind === 'IEND') {
      assert(!length && next === bytes.length, path + ': invalid end chunk');
      end = true;
      break;
    }
    offset = next;
  }
  assert(size && end && compressed.length, path + ': incomplete PNG');
  const [width, height] = size;
  const stride = width * 3 + 1;
  const scanlines = inflateSync(Buffer.concat(compressed), {maxOutputLength: stride * height});
  assert.equal(scanlines.length, stride * height, path + ': invalid scanline size');
  const rgb = Buffer.alloc(width * height * 3);
  for (let y = 0; y < height; y++) {
    assert.equal(scanlines[y * stride], 0, path + ': expected filter 0');
    scanlines.copy(rgb, y * (stride - 1), y * stride + 1, (y + 1) * stride);
  }
  return {size, rgb};
}

export function comparePng(actual: string, reference: string): {mean: number; fraction: number} {
  const first = readPng(actual);
  const second = readPng(reference);
  assert.deepEqual(first.size, second.size, 'Different image dimensions');
  let total = 0;
  let above12 = 0;
  for (let i = 0; i < first.rgb.length; i += 3) {
    const r = Math.abs(first.rgb[i] - second.rgb[i]);
    const g = Math.abs(first.rgb[i + 1] - second.rgb[i + 1]);
    const b = Math.abs(first.rgb[i + 2] - second.rgb[i + 2]);
    total += r + g + b;
    if (Math.max(r, g, b) > 12) above12++;
  }
  return {mean: total / first.rgb.length, fraction: above12 / (first.rgb.length / 3)};
}
