// A tiny observable value, and a hook that re-renders a component when it changes. This plays the
// part of Compose's mutableStateOf on Android and @Observable on the iPhone.

import { useEffect, useState } from "preact/hooks";

export class Store<T> {
  private listeners = new Set<() => void>();
  constructor(private value: T) {}

  get(): T {
    return this.value;
  }

  set(v: T) {
    if (Object.is(v, this.value)) return;
    this.value = v;
    this.listeners.forEach((l) => l());
  }

  update(f: (v: T) => T) {
    this.set(f(this.value));
  }

  subscribe(l: () => void): () => void {
    this.listeners.add(l);
    return () => this.listeners.delete(l);
  }
}

/** The store's current value; the component re-renders when it changes. */
export function useStore<T>(s: Store<T>): T {
  const [, tick] = useState(0);
  useEffect(() => s.subscribe(() => tick((n) => n + 1)), [s]);
  return s.get();
}

/** Re-renders when any of these change. */
export function useStores(...stores: Store<unknown>[]) {
  const [, tick] = useState(0);
  useEffect(() => {
    const offs = stores.map((s) => s.subscribe(() => tick((n) => n + 1)));
    return () => offs.forEach((o) => o());
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);
}
