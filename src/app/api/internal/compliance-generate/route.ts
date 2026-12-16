import { NextResponse } from 'next/server';
import { createClient } from '@supabase/supabase-js';

export const dynamic = 'force-dynamic';

/**
 * Creative Composites Compliance Generator
 *
 * Generates scheduled obligations for the current
 * Europe/London calendar date only.
 *
 * Historical daily obligations are not backfilled.
 *
 * The database function also handles initial weekly
 * obligations and prevents duplicate occurrences.
 */

export async function GET(request: Request) {
  try {
    // Check whether generation is enabled.
    if (
      process.env.COMPLIANCE_GENERATOR_ENABLED !== 'true'
    ) {
      return NextResponse.json(
        { error: 'Compliance generator disabled' },
        { status: 503 }
      );
    }

    // Verify the private scheduler password.
    const secret = process.env.CRON_SECRET;

    if (
      !secret ||
      request.headers.get('authorization') !==
        `Bearer ${secret}`
    ) {
      return NextResponse.json(
        { error: 'Unauthorised' },
        { status: 401 }
      );
    }

    // Load server-side Supabase credentials.
    const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
    const key = process.env.SUPABASE_SERVICE_ROLE_KEY;

    if (!url || !key) {
      return NextResponse.json(
        { error: 'Database not configured' },
        { status: 503 }
      );
    }

    const db = createClient(url, key, {
      auth: {
        persistSession: false,
        autoRefreshToken: false,
      },
    });

    // Determine today's date in the UK.
    // This automatically accounts for GMT and BST.
    const parts = new Intl.DateTimeFormat('en-GB', {
      timeZone: 'Europe/London',
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    }).formatToParts(new Date());

    const field = (type: string) =>
      parts.find((part) => part.type === type)?.value ?? '';

    const today =
      `${field('year')}-${field('month')}-${field('day')}`;

    // Generate today's obligations only.
    // Do not backfill previous calendar dates.
    const { data, error } = await db.rpc(
      'generate_compliance_obligations',
      {
        p_from: today,
        p_to: today,
      }
    );

    if (error) {
      console.error(
        '[compliance-generate] Generation failed',
        error
      );

      return NextResponse.json(
        { error: 'Compliance generation failed' },
        { status: 500 }
      );
    }

    return NextResponse.json(
      {
        success: true,
        generationDate: today,
        generated: data,
        historicalBackfill: false,
      },
      {
        headers: {
          'Cache-Control': 'no-store',
        },
      }
    );
  } catch (error) {
    console.error(
      '[compliance-generate] Unexpected error',
      error
    );

    return NextResponse.json(
      { error: 'Internal server error' },
      { status: 500 }
    );
  }
}
