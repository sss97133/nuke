/**
 * MIGRATE TO OBSERVATIONS
 *
 * Migrates existing auction_comments to the new vehicle_observations table.
 * Runs in batches to avoid timeouts. Self-continuing like backfill-comments.
 *
 * POST /functions/v1/migrate-to-observations
 * {
 *   "batch_size": 1000,
 *   "source_table": "auction_comments",  // or "vehicle_events", etc.
 *   "max_batches": 100
 * }
 */

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireAdminOrService, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { type HouseDb, sourcesByPlatform } from "./house.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

async function hashContent(content: string): Promise<string> {
  const encoder = new TextEncoder();
  const data = encoder.encode(content);
  const hashBuffer = await crypto.subtle.digest("SHA-256", data);
  const hashArray = Array.from(new Uint8Array(hashBuffer));
  return hashArray.map(b => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  // Service key or an active admin only: no end user calls this, and signed in is anyone while sign-up is open (2026-11-25).
  const notAdmin = await requireAdminOrService(req);
  if (notAdmin) return notAdmin;
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  const supabase = createClient(
    Deno.env.get("SUPABASE_URL") ?? "",
    projectSecretKey() ?? ""
  );

  try {
    const body = await req.json().catch(() => ({}));
    const batchSize = Math.min(body.batch_size || 1000, 5000);
    const sourceTable = body.source_table || "auction_comments";
    const maxBatches = body.max_batches || 100;
    const batchNumber = body.batch_number || 1;

    if (batchNumber > maxBatches) {
      return new Response(JSON.stringify({
        success: true,
        message: `Reached max batches (${maxBatches})`,
        batch_number: batchNumber
      }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    console.log(`=== MIGRATION BATCH ${batchNumber} (${sourceTable}) ===`);

    if (sourceTable === "auction_comments") {
      // Use pagination based on batch number
      const offset = (batchNumber - 1) * batchSize;

      // Get comments with pagination
      const { data: comments, error: fetchError } = await supabase
        .from("auction_comments")
        .select(`
          id,
          vehicle_id,
          platform,
          comment_text,
          posted_at,
          author_username,
          comment_type,
          sentiment,
          sentiment_score,
          has_question,
          has_media,
          bid_amount,
          is_seller
        `)
        .not("vehicle_id", "is", null)
        .not("comment_text", "is", null)
        .order("posted_at", { ascending: true })
        .range(offset, offset + batchSize - 1);

      if (fetchError) throw fetchError;

      console.log(`Batch ${batchNumber}: offset=${offset}, fetched=${comments?.length || 0} comments`);

      if (!comments?.length) {
        return new Response(JSON.stringify({
          success: true,
          message: "No more comments to migrate",
          batch_number: batchNumber,
          migrated: 0
        }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
      }

      // Check which comments already have observations
      const commentIds = comments.map(c => `comment-${c.id}`);
      const { data: existing, error: existingError } = await supabase
        .from("vehicle_observations")
        .select("source_identifier")
        .in("source_identifier", commentIds);
      // Without this list a comment copied earlier under another house would be copied twice.
      if (existingError) throw existingError;

      const existingIds = new Set((existing || []).map(e => e.source_identifier));

      // Filter to comments that need migration
      const missing = comments.filter(c => !existingIds.has(`comment-${c.id}`));

      // The house is the comment's own. A comment whose house is empty or has no source row is left out and counted.
      const sources = await sourcesByPlatform(supabase as unknown as HouseDb, missing.map(c => c.platform));
      const toMigrate = missing.filter(c => c.platform && sources.has(c.platform));
      const noHouse = missing.length - toMigrate.length;
      if (noHouse) console.warn(`${noHouse} comments skipped: no known house`);

      if (!toMigrate.length) {
        // Nothing left to copy in this batch, continue to next batch
        console.log(`Nothing to copy from ${comments.length} comments, continuing...`);
      } else {
        // Build observation records
        const observations = await Promise.all(toMigrate.map(async (c) => {
          const source = sources.get(c.platform)!;
          const kind = c.bid_amount ? "bid" : "comment";
          const contentHash = await hashContent(JSON.stringify({
            source: source.slug,
            kind,
            identifier: `comment-${c.id}`,
            text: c.comment_text
          }));

          // Map existing sentiment to confidence
          let confidenceScore = source.trust;
          if (c.sentiment) confidenceScore += 0.05;

          return {
            vehicle_id: c.vehicle_id,
            vehicle_match_confidence: 1.0, // Direct link from original table
            observed_at: c.posted_at,
            source_id: source.id,
            source_identifier: `comment-${c.id}`,
            kind,
            content_text: c.comment_text,
            content_hash: contentHash,
            structured_data: {
              author_username: c.author_username,
              comment_type: c.comment_type,
              has_question: c.has_question,
              has_media: c.has_media,
              is_seller: c.is_seller,
              bid_amount: c.bid_amount,
              // Preserve existing sentiment analysis
              legacy_sentiment: c.sentiment,
              legacy_sentiment_score: c.sentiment_score
            },
            confidence: "high",
            confidence_score: confidenceScore,
            is_processed: !!c.sentiment, // Mark as processed if already had sentiment
            extraction_metadata: {
              migrated_from: "auction_comments",
              migration_batch: batchNumber,
              original_id: c.id
            }
          };
        }));

        // Insert in chunks to avoid payload limits
        const chunkSize = 100;
        let inserted = 0;
        for (let i = 0; i < observations.length; i += chunkSize) {
          const chunk = observations.slice(i, i + chunkSize);
          const { error: insertError } = await supabase
            .from("vehicle_observations")
            .upsert(chunk, { onConflict: "source_id,source_identifier,kind,content_hash" });

          if (insertError) {
            console.error(`Insert error for chunk ${i}:`, insertError);
          } else {
            inserted += chunk.length;
          }
        }

        console.log(`Migrated ${inserted}/${toMigrate.length} comments`);
      }

      // Self-continue
      const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
      const serviceKey = projectSecretKey() ?? "";

      fetch(`${supabaseUrl}/functions/v1/migrate-to-observations`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "Authorization": `Bearer ${serviceKey}`
        },
        body: JSON.stringify({
          batch_size: batchSize,
          source_table: sourceTable,
          max_batches: maxBatches,
          batch_number: batchNumber + 1
        })
      }).catch(e => console.error("Failed to trigger next batch:", e));

      await new Promise(resolve => setTimeout(resolve, 100));

      return new Response(JSON.stringify({
        success: true,
        batch_number: batchNumber,
        comments_in_batch: comments.length,
        migrated: toMigrate.length,
        already_existed: comments.length - missing.length,
        skipped_no_house: noHouse,
        continuing: true
      }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    return new Response(JSON.stringify({
      error: `Unknown source_table: ${sourceTable}`,
      supported: ["auction_comments"]
    }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });

  } catch (e: any) {
    console.error("Error:", e);
    return new Response(JSON.stringify({ error: e.message }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" }
    });
  }
});
