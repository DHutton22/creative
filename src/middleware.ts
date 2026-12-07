import { NextResponse, type NextRequest } from "next/server";
import { updateSession } from "@/lib/supabase/middleware";

const MOCK_PREVIEW_PATHS = new Set([
  "/admin/templates/folders-preview",
  "/admin/dashboard/compliance-preview",
]);

export async function middleware(request: NextRequest) {
  // The mock previews are deliberately unauthenticated and self-contained.
  // Keep this bypass exact so all other routes retain normal auth handling.
  if (MOCK_PREVIEW_PATHS.has(request.nextUrl.pathname)) {
    return NextResponse.next();
  }

  return await updateSession(request);
}

export const config = {
  matcher: [
    /*
     * Match all request paths except for the ones starting with:
     * - _next/static (static files)
     * - _next/image (image optimization files)
     * - favicon.ico (favicon file)
     * - public folder files
     */
    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",
  ],
};
