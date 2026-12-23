import type { JSX } from "@solidjs/web";
import { cn } from "~/lib/utils";

export function Card(props: { class?: string; children?: JSX.Element }) {
  return (
    <section
      class={cn(
        "rounded-lg bg-[hsl(var(--surface-1))] p-4 ring-1 ring-inset ring-[hsl(var(--border-subtle))]",
        props.class,
      )}
    >
      {props.children}
    </section>
  );
}

export function Input(props: JSX.InputHTMLAttributes<HTMLInputElement>) {
  return (
    <input
      {...props}
      class={cn(
        "h-8 rounded-md border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] px-2.5 text-sm text-[hsl(var(--text-primary))] placeholder:text-[hsl(var(--text-muted))] focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[hsl(var(--ring))]",
        props.class,
      )}
    />
  );
}
