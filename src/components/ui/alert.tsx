import { AlertCircle, CheckCircle2, Info, TriangleAlert } from "lucide-react";
import { cn } from "@/lib/utils";

export interface AlertProps extends React.HTMLAttributes<HTMLDivElement> {
  variant?: "info" | "success" | "warning" | "danger";
  title?: string;
}

const alertStyles = {
  info: {
    className: "alert-info",
    icon: Info,
  },
  success: {
    className: "alert-success",
    icon: CheckCircle2,
  },
  warning: {
    className: "alert-warning",
    icon: TriangleAlert,
  },
  danger: {
    className: "alert-danger",
    icon: AlertCircle,
  },
} as const;

export function Alert({
  variant = "info",
  title,
  className,
  children,
  ...props
}: AlertProps) {
  const { className: variantClassName, icon: Icon } = alertStyles[variant];
  const isError = variant === "danger";

  return (
    <div
      className={cn("alert", variantClassName, className)}
      role={isError ? "alert" : "status"}
      aria-live={isError ? "assertive" : "polite"}
      {...props}
    >
      <Icon aria-hidden="true" className="alert-icon" />
      <div className="alert-content">
        {title && <p className="alert-title">{title}</p>}
        {children && <div className="alert-description">{children}</div>}
      </div>
    </div>
  );
}
