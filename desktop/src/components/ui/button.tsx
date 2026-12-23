import type { JSX, ValidComponent } from "@solidjs/web";
import { omit } from "solid-js";
import * as ButtonPrimitive from "@kobalte/core/button";
import type { PolymorphicProps } from "@kobalte/core/polymorphic";
import { cva, type VariantProps } from "class-variance-authority";

import { cn } from "~/lib/utils";

const buttonVariants = cva(
  "inline-flex min-h-[32px] items-center justify-center gap-1.5 whitespace-nowrap rounded-md text-xs font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-[hsl(var(--ring))] disabled:pointer-events-none disabled:opacity-50",
  {
    variants: {
      variant: {
        default: "bg-[hsl(var(--copper))] text-[hsl(var(--copper-ink))] hover:opacity-90",
        outline:
          "border border-[hsl(var(--border-subtle))] bg-[hsl(var(--surface-1))] text-[hsl(var(--text-primary))] hover:bg-[hsl(var(--surface-2))]",
        secondary:
          "bg-[hsl(var(--surface-2))] text-[hsl(var(--text-primary))] hover:bg-[hsl(var(--surface-3))]",
        ghost: "text-[hsl(var(--text-muted))] hover:bg-[hsl(var(--surface-2))] hover:text-[hsl(var(--text-primary))]",
        destructive: "bg-[hsl(var(--status-error))] text-[hsl(var(--destructive-foreground))] hover:opacity-90",
      },
      size: {
        default: "h-8 px-3",
        sm: "h-7 px-2.5",
        icon: "h-8 w-8 px-0",
      },
    },
    defaultVariants: {
      variant: "outline",
      size: "default",
    },
  },
);

type ButtonProps<T extends ValidComponent = "button"> = ButtonPrimitive.ButtonRootProps<T> &
  VariantProps<typeof buttonVariants> & { class?: string | undefined; children?: JSX.Element };

export const Button = <T extends ValidComponent = "button">(props: PolymorphicProps<T, ButtonProps<T>>) => {
  const others = omit(props as ButtonProps, "variant", "size", "class");
  return (
    <ButtonPrimitive.Root
      class={cn(buttonVariants({ variant: props.variant, size: props.size }), props.class)}
      {...others}
    />
  );
};
