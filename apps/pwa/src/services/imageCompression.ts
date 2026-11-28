import type { UploadImageMetadata, UploadMode } from '../../../../packages/pairing-client/client';

export const COMPRESSION_MAX_EDGE = 1600;
export const COMPRESSION_JPEG_QUALITY = 0.82;
export const ORIGINAL_HEIC_JPEG_QUALITY = 0.95;
export const FAST_PATH_MAX_BYTES = 250 * 1024;

export interface PreparedUploadImage {
  file: File;
  metadata: Required<UploadImageMetadata>;
  skippedReencode: boolean;
}

/**
 * Parses JPEG APP1 EXIF Orientation tag (0x0112) supporting both little-endian ('II')
 * and big-endian ('MM') TIFF headers. Returns 1 for non-JPEG or missing/malformed EXIF.
 */
export function parseExifOrientation(bytes: Uint8Array): number {
  if (bytes.length < 4 || bytes[0] !== 0xff || bytes[1] !== 0xd8) {
    return 1;
  }

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let offset = 2;

  while (offset + 4 <= bytes.length) {
    if (bytes[offset] !== 0xff) {
      offset += 1;
      continue;
    }
    while (offset < bytes.length && bytes[offset] === 0xff) {
      offset += 1;
    }
    if (offset >= bytes.length) break;

    const marker = bytes[offset];
    offset += 1;

    // SOS (0xDA) or EOI (0xD9) marks end of metadata headers
    if (marker === 0xda || marker === 0xd9) break;
    // Standalone markers without length field (RST0..RST7, TEM, SOI)
    if (marker === 0x00 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) continue;

    if (offset + 2 > bytes.length) break;
    const segmentLength = view.getUint16(offset, false);
    if (segmentLength < 2 || offset + segmentLength > bytes.length) break;

    if (marker === 0xe1 && segmentLength >= 16) {
      const dataStart = offset + 2;
      // Check "Exif\0\0"
      if (
        bytes[dataStart] === 0x45 &&
        bytes[dataStart + 1] === 0x78 &&
        bytes[dataStart + 2] === 0x69 &&
        bytes[dataStart + 3] === 0x66 &&
        bytes[dataStart + 4] === 0x00 &&
        bytes[dataStart + 5] === 0x00
      ) {
        const tiffStart = dataStart + 6;
        const tiffEnd = offset + segmentLength;
        if (tiffStart + 8 > tiffEnd) break;

        const b0 = bytes[tiffStart];
        const b1 = bytes[tiffStart + 1];
        let littleEndian: boolean;
        if (b0 === 0x49 && b1 === 0x49) {
          littleEndian = true;
        } else if (b0 === 0x4d && b1 === 0x4d) {
          littleEndian = false;
        } else {
          return 1;
        }

        if (view.getUint16(tiffStart + 2, littleEndian) !== 0x002a) {
          return 1;
        }

        const ifdOffset = view.getUint32(tiffStart + 4, littleEndian);
        const ifdStart = tiffStart + ifdOffset;
        if (ifdOffset < 8 || ifdStart + 2 > tiffEnd) {
          return 1;
        }

        const entryCount = view.getUint16(ifdStart, littleEndian);
        for (let i = 0; i < entryCount; i++) {
          const entryPos = ifdStart + 2 + i * 12;
          if (entryPos + 12 > tiffEnd) break;
          const tag = view.getUint16(entryPos, littleEndian);
          if (tag === 0x0112) {
            const type = view.getUint16(entryPos + 2, littleEndian);
            const count = view.getUint32(entryPos + 4, littleEndian);
            if (type === 3 && count >= 1) {
              const orientation = view.getUint16(entryPos + 8, littleEndian);
              return orientation >= 1 && orientation <= 8 ? orientation : 1;
            }
          }
        }
        return 1;
      }
    }

    offset += segmentLength;
  }

  return 1;
}

export function computeOrientedDimensions(
  width: number,
  height: number,
  orientation: number,
): { width: number; height: number } {
  const safeW = Math.max(1, Math.round(width));
  const safeH = Math.max(1, Math.round(height));
  if (orientation >= 5 && orientation <= 8) {
    return { width: safeH, height: safeW };
  }
  return { width: safeW, height: safeH };
}

export function computeTargetDimensions(
  width: number,
  height: number,
  maxEdge: number = COMPRESSION_MAX_EDGE,
): { width: number; height: number } {
  if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0) {
    return { width: 1, height: 1 };
  }
  const longest = Math.max(width, height);
  if (!Number.isFinite(maxEdge) || maxEdge <= 0 || longest <= maxEdge) {
    return { width: Math.max(1, Math.round(width)), height: Math.max(1, Math.round(height)) };
  }
  const scale = maxEdge / longest;
  return {
    width: Math.max(1, Math.round(width * scale)),
    height: Math.max(1, Math.round(height * scale)),
  };
}

function parseRawHeaderDimensions(bytes: Uint8Array): { width: number; height: number } | null {
  if (bytes.length < 24) return null;
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);

  // PNG IHDR
  if (
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47 &&
    bytes[12] === 0x49 &&
    bytes[13] === 0x48 &&
    bytes[14] === 0x44 &&
    bytes[15] === 0x52
  ) {
    return {
      width: view.getUint32(16, false),
      height: view.getUint32(20, false),
    };
  }

  // JPEG SOF
  if (bytes[0] === 0xff && bytes[1] === 0xd8) {
    let offset = 2;
    while (offset + 4 <= bytes.length) {
      if (bytes[offset] !== 0xff) {
        offset += 1;
        continue;
      }
      while (offset < bytes.length && bytes[offset] === 0xff) offset += 1;
      if (offset >= bytes.length) break;
      const marker = bytes[offset];
      offset += 1;
      if (marker === 0xda || marker === 0xd9) break;
      if (marker === 0x00 || marker === 0x01 || (marker >= 0xd0 && marker <= 0xd8)) continue;
      if (offset + 2 > bytes.length) break;
      const len = view.getUint16(offset, false);
      if (len < 2 || offset + len > bytes.length) break;
      const isSof =
        (marker >= 0xc0 && marker <= 0xc3) ||
        (marker >= 0xc5 && marker <= 0xc7) ||
        (marker >= 0xc9 && marker <= 0xcb) ||
        (marker >= 0xcd && marker <= 0xcf);
      if (isSof && len >= 7) {
        return {
          height: view.getUint16(offset + 3, false),
          width: view.getUint16(offset + 5, false),
        };
      }
      offset += len;
    }
  }

  // WebP RIFF....WEBP
  if (
    bytes.length >= 30 &&
    bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
    bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
  ) {
    const chunk = String.fromCharCode(bytes[12], bytes[13], bytes[14], bytes[15]);
    if (chunk === 'VP8X' && bytes.length >= 30) {
      const w = 1 + (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16));
      const h = 1 + (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16));
      return { width: w, height: h };
    }
    if (chunk === 'VP8 ' && bytes.length >= 30 && bytes[23] === 0x9d && bytes[24] === 0x01 && bytes[25] === 0x2a) {
      return {
        width: view.getUint16(26, true) & 0x3fff,
        height: view.getUint16(28, true) & 0x3fff,
      };
    }
    if (chunk === 'VP8L' && bytes.length >= 25 && bytes[20] === 0x2f) {
      const bits = view.getUint32(21, true);
      return {
        width: (bits & 0x3fff) + 1,
        height: ((bits >> 14) & 0x3fff) + 1,
      };
    }
  }

  return null;
}

function detectMimeType(file: File, bytes: Uint8Array): string {
  if (file.type) return file.type.toLowerCase();
  if (bytes.length >= 2 && bytes[0] === 0xff && bytes[1] === 0xd8) return 'image/jpeg';
  if (bytes.length >= 4 && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47) return 'image/png';
  if (
    bytes.length >= 12 &&
    bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46 &&
    bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
  ) {
    return 'image/webp';
  }
  const lower = (file.name || '').toLowerCase();
  if (/\.jpe?g$/.test(lower)) return 'image/jpeg';
  if (/\.png$/.test(lower)) return 'image/png';
  if (/\.webp$/.test(lower)) return 'image/webp';
  if (/\.heic$/.test(lower)) return 'image/heic';
  if (/\.heif$/.test(lower)) return 'image/heif';
  return '';
}

interface DecodedImage {
  source: CanvasImageSource & { close?: () => void };
  width: number;
  height: number;
  alreadyOriented: boolean;
}

async function decodeImageSource(file: File): Promise<DecodedImage | null> {
  if (typeof createImageBitmap === 'function') {
    try {
      const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' });
      return {
        source: bitmap as unknown as CanvasImageSource & { close?: () => void },
        width: bitmap.width,
        height: bitmap.height,
        alreadyOriented: true,
      };
    } catch {
      try {
        const bitmap = await createImageBitmap(file);
        return {
          source: bitmap as unknown as CanvasImageSource & { close?: () => void },
          width: bitmap.width,
          height: bitmap.height,
          alreadyOriented: false,
        };
      } catch {
        // Fall through to HTMLImageElement
      }
    }
  }

  if (typeof Image === 'function' && typeof URL !== 'undefined' && typeof URL.createObjectURL === 'function') {
    try {
      const img = await new Promise<HTMLImageElement>((resolve, reject) => {
        const image = new Image();
        const url = URL.createObjectURL(file);
        image.onload = () => {
          URL.revokeObjectURL(url);
          resolve(image);
        };
        image.onerror = () => {
          URL.revokeObjectURL(url);
          reject(new Error('Image decoding unavailable.'));
        };
        image.src = url;
      });
      return {
        source: img,
        width: img.naturalWidth || img.width,
        height: img.naturalHeight || img.height,
        alreadyOriented: false,
      };
    } catch {
      return null;
    }
  }

  return null;
}

function drawOrientedToCanvas(
  ctx: CanvasRenderingContext2D,
  source: CanvasImageSource,
  srcWidth: number,
  srcHeight: number,
  targetWidth: number,
  targetHeight: number,
  orientation: number,
  alreadyOriented: boolean,
): void {
  if (alreadyOriented || orientation === 1) {
    ctx.drawImage(source, 0, 0, targetWidth, targetHeight);
    return;
  }

  ctx.save();
  switch (orientation) {
    case 2:
      ctx.translate(targetWidth, 0);
      ctx.scale(-1, 1);
      ctx.drawImage(source, 0, 0, targetWidth, targetHeight);
      break;
    case 3:
      ctx.translate(targetWidth, targetHeight);
      ctx.rotate(Math.PI);
      ctx.drawImage(source, 0, 0, targetWidth, targetHeight);
      break;
    case 4:
      ctx.translate(0, targetHeight);
      ctx.scale(1, -1);
      ctx.drawImage(source, 0, 0, targetWidth, targetHeight);
      break;
    case 5:
      ctx.rotate(0.5 * Math.PI);
      ctx.scale(1, -1);
      ctx.drawImage(source, 0, 0, srcWidth, srcHeight, 0, -targetWidth, targetHeight, targetWidth);
      break;
    case 6:
      ctx.rotate(0.5 * Math.PI);
      ctx.translate(0, -targetWidth);
      ctx.drawImage(source, 0, 0, srcWidth, srcHeight, 0, 0, targetHeight, targetWidth);
      break;
    case 7:
      ctx.rotate(0.5 * Math.PI);
      ctx.translate(targetHeight, -targetWidth);
      ctx.scale(-1, 1);
      ctx.drawImage(source, 0, 0, srcWidth, srcHeight, 0, 0, targetHeight, targetWidth);
      break;
    case 8:
      ctx.rotate(-0.5 * Math.PI);
      ctx.translate(-targetHeight, 0);
      ctx.drawImage(source, 0, 0, srcWidth, srcHeight, 0, 0, targetHeight, targetWidth);
      break;
    default:
      ctx.drawImage(source, 0, 0, targetWidth, targetHeight);
  }
  ctx.restore();
}

function toSafeJpegFilename(originalName: string): string {
  const base = (originalName || 'photo').replace(/\.[^.]+$/, '').replace(/[^a-zA-Z0-9_-]+/g, '-');
  return `${base || 'photo'}.jpg`;
}

export async function prepareImageForUpload(
  file: File,
  mode: UploadMode = 'compressed',
): Promise<PreparedUploadImage> {
  const name = file.name || 'photo.jpg';
  const rawBytes = new Uint8Array(await file.arrayBuffer());
  const effectiveMime = detectMimeType(file, rawBytes);
  const isHeic =
    /\.heic$/i.test(name) ||
    /\.heif$/i.test(name) ||
    effectiveMime === 'image/heic' ||
    effectiveMime === 'image/heif';
  const isStandardWebImage =
    !isHeic && ['image/jpeg', 'image/png', 'image/webp'].includes(effectiveMime);

  const orientation = parseExifOrientation(rawBytes);
  const headerDims = parseRawHeaderDimensions(rawBytes);

  if (mode === 'original' && isStandardWebImage) {
    let rawWidth = headerDims?.width || 0;
    let rawHeight = headerDims?.height || 0;
    let orientedDims: { width: number; height: number } | null = null;

    if (!rawWidth || !rawHeight) {
      const decoded = await decodeImageSource(file);
      if (decoded) {
        orientedDims = decoded.alreadyOriented
          ? { width: decoded.width, height: decoded.height }
          : computeOrientedDimensions(decoded.width, decoded.height, orientation);
        decoded.source.close?.();
      }
    } else {
      orientedDims = computeOrientedDimensions(rawWidth, rawHeight, orientation);
    }

    const finalW = orientedDims?.width || 0;
    const finalH = orientedDims?.height || 0;
    return {
      file,
      skippedReencode: true,
      metadata: {
        uploadMode: 'original',
        originalWidth: finalW,
        originalHeight: finalH,
        originalBytes: file.size,
        encodedWidth: finalW,
        encodedHeight: finalH,
        encodedBytes: file.size,
        exifBaked: false,
      },
    };
  }

  const decoded = await decodeImageSource(file);
  if (!decoded) {
    const fallbackDims = headerDims
      ? computeOrientedDimensions(headerDims.width, headerDims.height, orientation)
      : { width: 0, height: 0 };
    return {
      file,
      skippedReencode: true,
      metadata: {
        uploadMode: mode,
        originalWidth: fallbackDims.width,
        originalHeight: fallbackDims.height,
        originalBytes: file.size,
        encodedWidth: fallbackDims.width,
        encodedHeight: fallbackDims.height,
        encodedBytes: file.size,
        exifBaked: false,
      },
    };
  }

  try {
    const orientedOriginal = decoded.alreadyOriented
      ? { width: Math.max(1, Math.round(decoded.width)), height: Math.max(1, Math.round(decoded.height)) }
      : computeOrientedDimensions(decoded.width, decoded.height, orientation);

    const originalWidth = orientedOriginal.width;
    const originalHeight = orientedOriginal.height;

    if (
      mode === 'compressed' &&
      effectiveMime === 'image/jpeg' &&
      orientation === 1 &&
      Math.max(originalWidth, originalHeight) <= COMPRESSION_MAX_EDGE &&
      file.size <= FAST_PATH_MAX_BYTES
    ) {
      return {
        file,
        skippedReencode: true,
        metadata: {
          uploadMode: 'compressed',
          originalWidth,
          originalHeight,
          originalBytes: file.size,
          encodedWidth: originalWidth,
          encodedHeight: originalHeight,
          encodedBytes: file.size,
          exifBaked: true,
        },
      };
    }

    const maxEdge = mode === 'original' ? Number.POSITIVE_INFINITY : COMPRESSION_MAX_EDGE;
    const quality = mode === 'original' ? ORIGINAL_HEIC_JPEG_QUALITY : COMPRESSION_JPEG_QUALITY;
    const target = computeTargetDimensions(originalWidth, originalHeight, maxEdge);

    const canvas = document.createElement('canvas');
    canvas.width = target.width;
    canvas.height = target.height;
    const ctx = canvas.getContext('2d');
    if (!ctx) {
      return {
        file,
        skippedReencode: true,
        metadata: {
          uploadMode: mode,
          originalWidth,
          originalHeight,
          originalBytes: file.size,
          encodedWidth: originalWidth,
          encodedHeight: originalHeight,
          encodedBytes: file.size,
          exifBaked: false,
        },
      };
    }

    if (effectiveMime !== 'image/jpeg') {
      ctx.fillStyle = '#ffffff';
      ctx.fillRect(0, 0, target.width, target.height);
    }

    drawOrientedToCanvas(
      ctx,
      decoded.source,
      decoded.width,
      decoded.height,
      target.width,
      target.height,
      orientation,
      decoded.alreadyOriented,
    );

    const blob = await new Promise<Blob | null>(resolve =>
      canvas.toBlob(resolve, 'image/jpeg', quality),
    );
    if (!blob) {
      return {
        file,
        skippedReencode: true,
        metadata: {
          uploadMode: mode,
          originalWidth,
          originalHeight,
          originalBytes: file.size,
          encodedWidth: originalWidth,
          encodedHeight: originalHeight,
          encodedBytes: file.size,
          exifBaked: false,
        },
      };
    }

    const outFile = new File([blob], toSafeJpegFilename(name), {
      type: 'image/jpeg',
      lastModified: file.lastModified || Date.now(),
    });

    return {
      file: outFile,
      skippedReencode: false,
      metadata: {
        uploadMode: mode,
        originalWidth,
        originalHeight,
        originalBytes: file.size,
        encodedWidth: target.width,
        encodedHeight: target.height,
        encodedBytes: outFile.size,
        exifBaked: true,
      },
    };
  } finally {
    decoded.source.close?.();
  }
}
