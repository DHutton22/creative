"use client";

import { useEffect, useRef, useState } from "react";
import { Sidebar } from "@/components/layout/sidebar";
import { Header } from "@/components/layout/header";
import { AuthProvider } from "@/contexts/auth-context";
import { TourProvider } from "@/contexts/tour-context";
import { ToastProvider } from "@/contexts/toast-context";

function DashboardContent({ children }: { children: React.ReactNode }) {
  const [sidebarOpen, setSidebarOpen] = useState(false);
  const sidebarWasOpen = useRef(false);

  useEffect(() => {
    if (sidebarOpen && !sidebarWasOpen.current) {
      document
        .querySelector<HTMLElement>("#app-sidebar button, #app-sidebar a")
        ?.focus();
    } else if (!sidebarOpen && sidebarWasOpen.current) {
      document.getElementById("menu-toggle")?.focus();
    }

    sidebarWasOpen.current = sidebarOpen;
  }, [sidebarOpen]);

  useEffect(() => {
    if (!sidebarOpen) return;

    const handleKeyDown = (event: KeyboardEvent) => {
      if (event.key === "Escape") setSidebarOpen(false);
    };

    document.addEventListener("keydown", handleKeyDown);
    return () => document.removeEventListener("keydown", handleKeyDown);
  }, [sidebarOpen]);

  return (
    <>
      <a href="#main-content" className="skip-link">
        Skip to main content
      </a>
      <div className="app-shell bg-mesh">
        {/* Mobile overlay */}
        {sidebarOpen && (
          <button
            type="button"
            aria-label="Close navigation"
            onClick={() => setSidebarOpen(false)}
            style={{
              position: 'fixed',
              inset: 0,
              background: 'rgba(0, 0, 0, 0.4)',
              backdropFilter: 'blur(4px)',
              WebkitBackdropFilter: 'blur(4px)',
              zIndex: 40,
              display: 'block',
              animation: 'fadeIn 0.2s ease-out',
            }}
            className="mobile-overlay"
          />
        )}
        
        <Sidebar isOpen={sidebarOpen} onClose={() => setSidebarOpen(false)} />
        
        <div className="dashboard-main-column">
          <Header
            onMenuClick={() => setSidebarOpen((open) => !open)}
            sidebarOpen={sidebarOpen}
          />
          <main 
            id="main-content"
            tabIndex={-1}
            className="dashboard-main"
          >
            <div className="dashboard-page-content">
              {children}
            </div>
          </main>
        </div>
      </div>
    </>
  );
}

export default function DashboardLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  return (
    <AuthProvider>
      <TourProvider>
        <ToastProvider>
          <DashboardContent>{children}</DashboardContent>
        </ToastProvider>
      </TourProvider>
    </AuthProvider>
  );
}
