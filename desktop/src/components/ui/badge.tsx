import type { JSX } from "@solidjs/web";
import { omit } from "solid-js";
import { cva, type VariantProps } from "class-variance-authority";
import { cn } from "~/lib/utils";

const badgeVariants = cva(
  "inline-flex items-center rounded px-1.5 py-0.5 font-mono text-[11px] font-medium",
  {
    variants: {
      tone: {
        default: "bg-[hsl(var(--surface-2))] text-[hsl(var(--text-muted))]",
        primary: "bg-[hsl(var(--copper))] text-[hsl(var(--copper-ink))]",
        positive: "bg-[hsl(var(--status-running)/0.14)] text-[hsl(var(--status-running))]",
        warning: "bg-[hsl(var(--status-push)/0.14)] text-[hsl(var(--status-push))]",
        error: "bg-[hsl(var(--status-error)/0.14)] text-[hsl(var(--status-error))]",
      },
    },
    defaultVariants: { tone: "default" },
  },
);

export interface BadgeProps extends VariantProps<typeof badgeVariants> {
  class?: string;
  children?: JSX.Element;
}

export function Badge(props: BadgeProps) {
  const others = omit(props, "tone", "class");
  return <span class={cn(badgeVariants({ tone: props.tone }), props.class)} {...others} />;
}
