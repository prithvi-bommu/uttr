// Run with: deno test --allow-net supabase/tests/minutes-stream.deno.ts
// A real WebSocket through the handler, which the Node tests only imitate.

import { type Dependencies, handle } from "../functions/minutes/handler.ts";

Deno.test("a recording sent over a real connection is answered", async () => {
  let heard = 0;
  const calls: string[] = [];
  const dependencies: Dependencies = {
    // Takes a moment, as the real check can.
    identify: async () => {
      await new Promise((done) => setTimeout(done, 50));
      return { kind: "user", id: "11111111-2222-3333-4444-555555555555" };
    },
    database: (name) => {
      calls.push(name);
      return Promise.resolve({
        result: "reserved", seconds: 1, provider: "p", model: "m", paid_seconds: 9, trial_seconds: 0,
      });
    },
    provider: () => ({
      transcribe: (wav) => {
        heard = wav.length;
        return Promise.resolve("hello");
      },
      cleanUp: (text) => Promise.resolve(text),
    }),
    webhookAuthorization: undefined,
    webhookSigningSecret: undefined,
    now: () => Date.now(),
    background: () => {},
    upgrade: (request) => Deno.upgradeWebSocket(request),
  };
  const server = Deno.serve({ port: 0, onListen: () => {} }, (request) => handle(request, dependencies));

  const socket = new WebSocket(`ws://127.0.0.1:${server.addr.port}/minutes/stream`, {
    headers: { authorization: "Bearer t", "x-uttr-request-id": crypto.randomUUID() },
  });
  const messages: Record<string, unknown>[] = [];
  const closed = new Promise<CloseEvent>((done) => socket.onclose = done);
  socket.onmessage = ({ data }) => {
    messages.push(JSON.parse(data));
    if (messages.length > 1) return;
    for (let piece = 0; piece < 10; piece++) socket.send(new Uint8Array(4_800));
    socket.send(JSON.stringify({ type: "end", bytes: 48_000 }));
  };
  const { code } = await closed;
  await server.shutdown();

  const answer = messages[1] as { status: number; body: { text: string } };
  if (messages[0].type !== "ready" || answer?.status !== 200 || answer.body.text !== "hello") {
    throw new Error(`unexpected answers: ${JSON.stringify(messages)}`);
  }
  if (heard !== 44 + 48_000 || code !== 1000) throw new Error(`heard ${heard}, closed with ${code}`);
  if (calls.join() !== "minutes_reserve,minutes_settle") throw new Error(calls.join());
});
