"use client";

import { forwardRef, useId } from "react";
import { cn } from "@/lib/utils";
import { Check } from "lucide-react";

export interface CheckboxProps
  extends Omit<React.InputHTMLAttributes<HTMLInputElement>, "type"> {
  label?: string;
  error?: string;
}

const Checkbox = forwardRef<HTMLInputElement, CheckboxProps>(
  (
    {
      className,
      label,
      error,
      id,
      "aria-describedby": ariaDescribedBy,
      "aria-invalid": ariaInvalid,
      ...props
    },
    ref
  ) => {
    const generatedId = useId();
    const checkboxId = id ?? generatedId;
    const errorId = `${checkboxId}-error`;

    return (
      <div>
        <div className="flex min-h-[44px] items-center gap-3">
          <div className="relative flex items-center">
            <input
              ref={ref}
              id={checkboxId}
              type="checkbox"
              aria-invalid={error ? true : ariaInvalid}
              aria-describedby={
                [ariaDescribedBy, error ? errorId : undefined]
                  .filter(Boolean)
                  .join(" ") || undefined
              }
              className={cn(
                "peer h-6 w-6 shrink-0 rounded border border-border cursor-pointer appearance-none transition-colors",
                "checked:bg-primary checked:border-primary",
                "focus:outline-none focus-visible:ring-2 focus-visible:ring-primary focus-visible:ring-offset-2",
                "disabled:cursor-not-allowed disabled:opacity-50",
                error && "border-danger",
                className
              )}
              {...props}
            />
            <Check className="absolute left-0.5 top-0.5 w-4 h-4 text-white pointer-events-none opacity-0 peer-checked:opacity-100 transition-opacity" />
          </div>
          {label && (
            <label
              htmlFor={checkboxId}
              className={cn(
                "flex min-h-[44px] items-center text-sm cursor-pointer select-none",
                error ? "text-danger" : "text-foreground"
              )}
            >
              {label}
            </label>
          )}
        </div>
        {error && (
          <p id={errorId} className="mt-1.5 text-sm text-danger">
            {error}
          </p>
        )}
      </div>
    );
  }
);

Checkbox.displayName = "Checkbox";

export { Checkbox };


