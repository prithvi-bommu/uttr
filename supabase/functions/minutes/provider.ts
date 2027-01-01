// What a speech provider must do. The `provider` setting picks one by name.
// To add one: write a file like openai.ts and list it in index.ts.

export interface Provider {
  /** The words in a WAV recording. Empty when nothing was said. */
  transcribe(wav: Uint8Array, model: string, signal: AbortSignal): Promise<string>;
  /** The transcript with fillers and punctuation tidied. */
  cleanUp(transcript: string, model: string, signal: AbortSignal): Promise<string>;
}

/** Only the status is kept: a provider's error text never leaves the server. */
export class ProviderError extends Error {
  status: number;
  constructor(status: number) {
    super("provider request failed");
    this.status = status;
  }
}

/** `undefined` when the provider's key is not set. */
export type ProviderFactory = (
  secret: (name: string) => string | undefined,
  fetcher: typeof fetch,
) => Provider | undefined;
