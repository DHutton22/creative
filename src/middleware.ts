import { NextResponse, type NextRequest } from "next/server";
import { updateSession } from "@/lib/supabase/middleware";

const MOCK_PREVIEW_PATHS = new Set([
  "/admin/templates/folders-preview",
  "/admin/dashboard/compliance-preview",
  "/admin/dashboard/compliance-demo",
]);

export async function middleware(request: NextRequest) {
  if (MOCK_PREVIEW_PATHS.has(request.nextUrl.pathname)) {
    return NextResponse.next();
  }

  return updateSession(request);
}

export const config = {
  matcher: [
    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",
  ],
};
