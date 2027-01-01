// Reading a request body within limits, and measuring the recording in it.

/** The longest recording accepted, whatever the settings say. */
export const MAX_SECONDS = 330;
const HEADER_BYTES = 44;
const BYTES_PER_SECOND = 32_000; // 16 kHz, mono, 16-bit
export const MAX_WAV_BYTES = HEADER_BYTES + MAX_SECONDS * BYTES_PER_SECOND;

export type Body = Uint8Array | "too_large" | "too_slow" | "failed";

/** Stops as soon as the body passes `limit`, whatever Content-Length claimed. */
export async function readBody(request: Request, limit: number, timeoutMs: number): Promise<Body> {
  if (Number(request.headers.get("content-length") ?? 0) > limit) return "too_large";
  if (!request.body) return new Uint8Array();

  const reader = request.body.getReader();
  let timedOut = false;
  const timer = setTimeout(() => {
    timedOut = true;
    reader.cancel().catch(() => {});
  }, timeoutMs);

  const chunks: Uint8Array[] = [];
  let length = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (timedOut) return "too_slow";
      if (done) break;
      length += value.byteLength;
      if (length > limit) {
        reader.cancel().catch(() => {});
        return "too_large";
      }
      chunks.push(value);
    }
  } catch {
    return "failed";
  } finally {
    clearTimeout(timer);
  }

  const body = new Uint8Array(length);
  let offset = 0;
  for (const chunk of chunks) {
    body.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return body;
}

/**
 * The length of a recording in milliseconds, or `null` unless it is exactly
 * what the apps' `WAVEncoder` writes. The length comes from the bytes that
 * arrived; a header that disagrees with them is refused.
 */
export function wavMilliseconds(wav: Uint8Array): number | null {
  const dataBytes = wav.byteLength - HEADER_BYTES;
  if (dataBytes <= 0 || dataBytes % 2 !== 0) return null;

  const view = new DataView(wav.buffer, wav.byteOffset, HEADER_BYTES);
  const text = (at: number) => String.fromCharCode(...wav.subarray(at, at + 4));
  const valid = text(0) === "RIFF" &&
    view.getUint32(4, true) === 36 + dataBytes &&
    text(8) === "WAVE" &&
    text(12) === "fmt " &&
    view.getUint32(16, true) === 16 &&
    view.getUint16(20, true) === 1 && // PCM
    view.getUint16(22, true) === 1 && // mono
    view.getUint32(24, true) === 16_000 &&
    view.getUint32(28, true) === BYTES_PER_SECOND &&
    view.getUint16(32, true) === 2 &&
    view.getUint16(34, true) === 16 &&
    text(36) === "data" &&
    view.getUint32(40, true) === dataBytes;

  return valid ? Math.ceil((dataBytes * 1000) / BYTES_PER_SECOND) : null;
}
