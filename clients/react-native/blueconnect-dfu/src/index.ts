// Copyright © 2026 Stony Grey LLC.
// SPDX-License-Identifier: MIT

import { NativeModule, requireNativeModule } from 'expo';

/** Carries MCUmgr frames to a device and back. A frame is an 8-byte SMP header and a CBOR body. */
export interface McuMgrLink {
  /** The longest frame the link carries. */
  readonly maxFrameLength: number;

  /**
   * Sends one frame and returns the reply frame. Opens the session first if
   * none is open, which is how the device is reached again after it has reset.
   */
  exchange(frame: Uint8Array): Promise<Uint8Array>;

  /** Opens the session if none is open. */
  connect(): Promise<void>;

  /** Closes the session. */
  release(): Promise<void>;

  /** Calls `listener` each time the session's connection closes. Returns the function that removes the listener. */
  onDisconnected(listener: () => void): () => void;
}

/** The steps of an update. */
export type UpdateStep = 'checking' | 'uploading' | 'testing' | 'resetting' | 'confirming';

/** The version and hash of an image: a file's, or the one a device runs. */
export interface ImageInfo {
  /** Null when a device's image list gives no version. */
  readonly version: string | null;
  readonly hash: Uint8Array;
}

type Events = {
  exchange(event: { id: number; frame: string }): void;
  connect(event: { id: number }): void;
  release(event: object): void;
  step(event: { step: UpdateStep }): void;
  progress(event: { bytesSent: number; imageLength: number }): void;
};

declare class NativeDfu extends NativeModule<Events> {
  parseImage(image: Uint8Array): ImageInfo;
  readRunning(): Promise<ImageInfo>;
  update(image: Uint8Array, maxFrameLength: number): Promise<string | null>;
  cancel(): void | Promise<void>;
  disconnected(): void | Promise<void>;
  reply(id: number, frame: Uint8Array | null, error: string | null): void | Promise<void>;
}

/** An event carries a frame as base64 text, because an event body cannot hold bytes. */
function fromBase64(text: string): Uint8Array {
  const binary = globalThis.atob(text);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) {
    bytes[i] = binary.charCodeAt(i);
  }
  return bytes;
}

function message(error: unknown): string {
  return error instanceof Error ? error.message : String(error);
}

/**
 * Runs Nordic's update sequence on the host: the image is uploaded to the
 * second slot and marked for one trial start, the device is reset, and the
 * image is confirmed once the device answers again. One updater exists at a
 * time, because the host's events go to every updater.
 *
 * The host cannot call JavaScript. It sends an `exchange` or `connect` event
 * with a request id, and the updater answers through the host's `reply`
 * function with the same id.
 */
export class FirmwareUpdater {
  private readonly native = requireNativeModule<NativeDfu>('BlueConnectDfu');
  private readonly subscriptions: { remove(): void }[];
  private readonly removeDisconnected: () => void;
  private onStep: ((step: UpdateStep) => void) | null = null;
  private onProgress: ((bytesSent: number, imageLength: number) => void) | null = null;

  constructor(private readonly link: McuMgrLink) {
    this.subscriptions = [
      this.native.addListener('exchange', ({ id, frame }) => {
        link.exchange(fromBase64(frame)).then(
          (reply) => this.native.reply(id, reply, null),
          (error: unknown) => this.native.reply(id, null, message(error))
        );
      }),
      this.native.addListener('connect', ({ id }) => {
        link.connect().then(
          () => this.native.reply(id, null, null),
          (error: unknown) => this.native.reply(id, null, message(error))
        );
      }),
      this.native.addListener('release', () => {
        void link.release();
      }),
      this.native.addListener('step', ({ step }) => this.onStep?.(step)),
      this.native.addListener('progress', ({ bytesSent, imageLength }) => this.onProgress?.(bytesSent, imageLength)),
    ];
    this.removeDisconnected = link.onDisconnected(() => {
      void this.native.disconnected();
    });
  }

  /** Reads a signed image's MCUboot header. Throws for any other file. */
  parseImage(image: Uint8Array): ImageInfo {
    const parsed = this.native.parseImage(image);
    return { version: parsed.version, hash: new Uint8Array(parsed.hash) };
  }

  /** The image the device is running. */
  async readRunning(): Promise<ImageInfo> {
    const running = await this.native.readRunning();
    return { version: running.version ?? null, hash: new Uint8Array(running.hash) };
  }

  /**
   * Sends `image` and runs the update. Returns null when the sequence
   * completed, and otherwise the reason it stopped.
   *
   * The library also reports completion when MCUboot refused the image and
   * started the previous one. Compare `readRunning` with the image's hash to
   * find which image the device is running.
   */
  async update(
    image: Uint8Array,
    onStep: (step: UpdateStep) => void,
    onProgress: (bytesSent: number, imageLength: number) => void
  ): Promise<string | null> {
    this.onStep = onStep;
    this.onProgress = onProgress;
    try {
      return (await this.native.update(image, this.link.maxFrameLength)) ?? null;
    } catch (error) {
      return message(error);
    } finally {
      this.onStep = null;
      this.onProgress = null;
    }
  }

  /** Stops a running update. */
  cancel(): void {
    void this.native.cancel();
  }

  dispose(): void {
    this.removeDisconnected();
    for (const subscription of this.subscriptions) {
      subscription.remove();
    }
  }
}
