// A recording sent while the person is still talking, so that none of it is left
// to upload when they stop. Nothing is held, charged or sent to the provider
// until the app says the recording is complete: one that is cancelled or cut off
// is thrown away.
//
// The app sends 16-bit mono PCM at 24 kHz in binary messages, then
// {"type":"end","bytes":n}. We send {"type":"ready"} at the start, and at the
// end {"type":"answer","status":...,"body":...}: what an upload would have got.

/** What is used of a WebSocket. */
export interface Socket {
  binaryType: string;
  readyState: number;
  send(data: string): void;
  close(code?: number, reason?: string): void;
  addEventListener(type: string, listener: (event: { data?: unknown }) => void): void;
}

const SAMPLE_RATE = 24_000;
const BYTES_PER_SECOND = SAMPLE_RATE * 2;
// Supabase's free plan stops a function after 150 s, and the transcription needs
// its share. The apps upload anything longer.
export const MAX_STREAM_BYTES = 95 * BYTES_PER_SECOND;
const OPEN_MS = 105_000;

export const pcmMilliseconds = (pcmBytes: number) => Math.ceil((pcmBytes * 1000) / BYTES_PER_SECOND);

/** The pieces as one WAV file. */
export function wavFromPCM(pieces: Uint8Array[], pcmBytes: number): Uint8Array {
  const wav = new Uint8Array(44 + pcmBytes);
  const view = new DataView(wav.buffer);
  const text = (at: number, value: string) => wav.set(new TextEncoder().encode(value), at);
  text(0, "RIFF");
  view.setUint32(4, 36 + pcmBytes, true);
  text(8, "WAVEfmt ");
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true); // PCM
  view.setUint16(22, 1, true); // mono
  view.setUint32(24, SAMPLE_RATE, true);
  view.setUint32(28, BYTES_PER_SECOND, true);
  view.setUint16(32, 2, true);
  view.setUint16(34, 16, true);
  text(36, "data");
  view.setUint32(40, pcmBytes, true);
  let offset = 44;
  for (const piece of pieces) {
    wav.set(piece, offset);
    offset += piece.byteLength;
  }
  return wav;
}

/**
 * Collects the recording, then answers with what `finish` returns. Resolves when
 * the connection is over, which is how long the function has to stay running.
 */
export function receive(
  socket: Socket,
  finish: (wav: Uint8Array, milliseconds: number) => Promise<Response>,
  openMs = OPEN_MS,
): Promise<void> {
  return new Promise((over) => {
    let pieces: Uint8Array[] = [];
    let length = 0;
    let ended = false;

    const stop = (code: number, reason: string) => {
      ended = true;
      pieces = [];
      clearTimeout(timer);
      try {
        socket.close(code, reason);
      } catch {
        // Already closed.
      }
      over();
    };
    const timer = setTimeout(() => {
      if (!ended) stop(4408, "too_slow");
    }, openMs);

    const end = async (claimed: unknown) => {
      // Something got lost: the app still has the recording and uploads it.
      if (length === 0 || length % 2 !== 0 || claimed !== length) return stop(4400, "incomplete");
      ended = true;
      clearTimeout(timer);
      const wav = wavFromPCM(pieces, length);
      pieces = [];
      const answer = await finish(wav, pcmMilliseconds(length));
      const body = await answer.json();
      try {
        socket.send(JSON.stringify({ type: "answer", status: answer.status, body }));
      } catch {
        // They hung up. As with an upload, it is charged.
      }
      stop(1000, "done");
    };

    const ready = () => socket.send(JSON.stringify({ type: "ready" }));

    socket.binaryType = "arraybuffer";
    socket.addEventListener("open", ready);
    socket.addEventListener("message", ({ data }) => {
      if (ended) return;
      if (data instanceof ArrayBuffer) {
        length += data.byteLength;
        if (length > MAX_STREAM_BYTES) return stop(4413, "too_long");
        pieces.push(new Uint8Array(data));
        return;
      }
      let message: { type?: unknown; bytes?: unknown } | null = null;
      try {
        message = JSON.parse(String(data));
      } catch {
        // Refused below.
      }
      if (message?.type !== "end") return stop(4400, "bad_message");
      end(message.bytes).catch(() => stop(1011, "unavailable"));
    });
    // Once ended, the answer is still being worked out.
    for (const type of ["close", "error"]) {
      socket.addEventListener(type, () => {
        if (!ended) stop(1000, "gone");
      });
    }
    if (socket.readyState === 1) ready();
  });
}
