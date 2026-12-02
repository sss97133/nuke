/**
 * REFERENCE DOCUMENT INDEXING PIPELINE
 * Powered by Gemini 1.5 Pro (2M Context Window)
 */

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { getUserApiKey } from '../_shared/getUserApiKey.ts'
import { enrichReceiptProducts } from './receiptProducts.ts';
import { authenticateWriter, isServiceCaller, requireAdminOrService, requireWriteAuth } from '../_shared/writeGuard.ts';
import { projectSecretKey } from "../_shared/supabaseKeys.ts";
import { geminiFetch } from '../_shared/geminiGuard.ts';
import { recordSuppliedDocument, recordSuppliedReference, ReferenceError, sha256 } from './suppliedReference.ts';
import { recordCatalogTextSource } from './catalogTextSource.ts';
import { recordAttestedPdfText } from './attestedPdfText.ts';
import { recordCatalogPageMembership } from './catalogPageMembership.ts';
import { recordCatalogPageWordGeometry } from './catalogPageWordGeometry.ts';
import { recordCatalogDocumentPageWordGeometry } from './catalogDocumentPageWordGeometry.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders })

  try {
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      // Support both env var names (some functions use SUPABASE_SERVICE_ROLE_KEY)
      projectSecretKey() ?? '',
      { auth: { persistSession: false, detectSessionInUrl: false } }
    )

    const body = await req.json();
    if (body.mode === 'catalog_document_page_word_geometry') {
      try {
        const result=await recordCatalogDocumentPageWordGeometry(body,{
          authorize:()=>isServiceCaller(req),
          async record(catalogId,documentId,page,pdfSha256,geometry,version,actor,runId,verifiedAt) {
            const {data,error}=await supabase.rpc('record_catalog_document_page_word_geometry',{
              p_catalog:catalogId,p_document:documentId,p_page:page,p_pdf_sha256:pdfSha256,p_geometry:geometry,
              p_extractor_version:version,p_actor:actor,p_run_id:runId,p_verified_at:verifiedAt,
            });
            if(error)throw new ReferenceError('catalog_word_source_not_recorded',409);
            return data;
          },
        });
        return Response.json(result,{headers:corsHeaders});
      } catch(error) {
        return Response.json({success:false,error:error instanceof ReferenceError?error.code:'catalog_word_persistence_failed',model_calls:0},
          {status:error instanceof ReferenceError?error.status:500,headers:corsHeaders});
      }
    }
    if (body.mode === 'catalog_page_word_geometry') {
      try {
        const result = await recordCatalogPageWordGeometry(body, {
          authorize: () => isServiceCaller(req),
          async record(catalogId, page, edition, geometry, extractorVersion) {
            const { data, error } = await supabase.rpc('record_catalog_page_word_geometry', {
              p_catalog: catalogId, p_page: page, p_edition_sha256: edition, p_geometry: geometry, p_extractor_version: extractorVersion,
            });
            if (error) throw new ReferenceError('catalog_word_source_not_recorded', 409);
            return data;
          },
        });
        return Response.json(result, { headers: corsHeaders });
      } catch (error) {
        return Response.json({ success:false, error:error instanceof ReferenceError ? error.code : 'catalog_word_persistence_failed', model_calls:0 },
          { status:error instanceof ReferenceError ? error.status : 500, headers:corsHeaders });
      }
    }
    if (body.mode === 'catalog_page_membership') {
      try {
        const result = await recordCatalogPageMembership(body, {
          authorize: () => isServiceCaller(req),
          async record(catalog, pages) {
            const { data, error } = await supabase.rpc('record_catalog_page_membership', { p_catalog: catalog, p_pages: pages });
            if (error) throw new ReferenceError('catalog_page_source_not_recorded', 409);
            return data;
          },
        });
        return Response.json(result, { headers: corsHeaders });
      } catch (error) {
        return Response.json({ success: false, error: error instanceof ReferenceError ? error.code : 'catalog_page_persistence_failed', model_calls: 0 },
          { status: error instanceof ReferenceError ? error.status : 500, headers: corsHeaders });
      }
    }
    if (body.mode === 'attested_pdf_text') {
      try {
        const result = await recordAttestedPdfText(body, {
          authorize: () => isServiceCaller(req),
          async record(source, pages) {
            const { data, error } = await supabase.rpc('record_attested_pdf_text', { p_source: source, p_pages: pages });
            if (error) throw new ReferenceError('attested_pdf_source_not_recorded', 409);
            return data;
          },
        });
        return Response.json(result, { headers: corsHeaders });
      } catch (error) {
        return Response.json({ success: false, error: error instanceof ReferenceError ? error.code : 'attested_pdf_persistence_failed', model_calls: 0 },
          { status: error instanceof ReferenceError ? error.status : 500, headers: corsHeaders });
      }
    }
    if (body.mode === 'retained_catalog_text') {
      try {
        const result = await recordCatalogTextSource(body, {
          authorize: () => isServiceCaller(req),
          projectUrl: Deno.env.get('SUPABASE_URL') ?? '',
          async record(source) {
            const { data, error } = await supabase.rpc('record_catalog_text_source', { p_source: source });
            if (error) throw new ReferenceError('catalog_text_source_not_recorded', 409);
            return data;
          },
        });
        return Response.json(result, { headers: corsHeaders });
      } catch (error) {
        return Response.json({ success: false, error: error instanceof ReferenceError ? error.code : 'catalog_text_persistence_failed', model_calls: 0 },
          { status: error instanceof ReferenceError ? error.status : 500, headers: corsHeaders });
      }
    }
    if (body.mode === 'supplied_reference' || body.mode === 'supplied_document') {
      try {
        const record = body.mode === 'supplied_document' ? recordSuppliedDocument : recordSuppliedReference;
        const result = await record(body, {
          authorize: () => isServiceCaller(req),
          async retain(bytes, hash) {
            const storage = supabase.storage.from('reference-docs');
            const path = `supplied/${hash}.pdf`;
            const saved = await storage.upload(path, bytes, { contentType: 'application/pdf', upsert: false,
              metadata: { sha256: hash, source_role: 'public_reference' } });
            if (!saved.error) return;
            if (!['409', '400'].includes(String(saved.error.statusCode)) || !/already exists|duplicate/i.test(saved.error.message)) {
              throw new ReferenceError('reference_bytes_not_retained', 502);
            }
            const retained = await storage.download(path);
            if (retained.error || !retained.data || retained.data.size !== bytes.length
              || await sha256(new Uint8Array(await retained.data.arrayBuffer())) !== hash) {
              throw new ReferenceError('reference_existing_bytes_mismatch', 409);
            }
          },
          async record(document, pages, reader, reviewedAt) {
            const { data, error } = await supabase.rpc('record_supplied_reference_document', {
              p_document: document, p_pages: pages, p_reader: reader, p_reviewed_at: reviewedAt,
            });
            if (error) throw new ReferenceError('reference_source_not_recorded', 409);
            return data;
          },
          async ingest(observation) {
            const { data, error } = await supabase.functions.invoke('ingest-observation', {
              body: observation, headers: { apikey: projectSecretKey() ?? '' },
            });
            if (error) throw new ReferenceError('reference_observation_not_persisted', 502);
            return data;
          },
          async project(observationId) {
            const { data, error } = await supabase.rpc('project_reference_assembly', { p_observation_id: observationId });
            if (error) throw new ReferenceError('reference_projection_refused', 409);
            return data;
          },
        });
        return Response.json(result, { headers: corsHeaders });
      } catch (error) {
        return Response.json({ success: false, error: error instanceof ReferenceError ? error.code : 'reference_persistence_failed', model_calls: 0 },
          { status: error instanceof ReferenceError ? error.status : 500, headers: corsHeaders });
      }
    }
    if (body.mode === 'receipt_products') {
      if (!(await isServiceCaller(req))) return new Response(JSON.stringify({ error: 'service_role required' }), { status: 403, headers: corsHeaders });
      return new Response(JSON.stringify(await enrichReceiptProducts(supabase, body)), { headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
    }
    if (body.mode === 'extract_parts') {
      // This legacy path writes model output directly into catalog_parts,
      // without an exact retained listing or application witness. Keep the
      // source-custody modes above available while that admission is rebuilt.
      return Response.json({ success: false, error: 'catalog_source_scope_unqualified', model_calls: 0 },
        { status: 409, headers: corsHeaders });
    }
    const { document_id, pdf_url, user_id, mode, page_start, page_end } = body
    if (!pdf_url) throw new Error('Missing pdf_url')
    // user_id picks whose provider key pays for the read: a signed-in caller may name only themself; anyone else
    // needs the service key or an active admin (2026-11-25). Whether the caller owns document_id is checked in the
    // row-owner work.
    const writer = await authenticateWriter(req)
    const namesSelf = writer.ok && writer.caller.kind === 'user' && typeof user_id === 'string' && user_id === writer.caller.userId
    if (!namesSelf) {
      const notAdmin = await requireAdminOrService(req, { headers: corsHeaders })
      if (notAdmin) return notAdmin
    }

    const processingMode = mode || 'structure' // 'structure' | 'extract_parts'
    console.log(`Indexing: ${pdf_url} [${processingMode}] Pages: ${page_start || 'all'}-${page_end || 'all'}`)

    // Get API Key
    // Support both secret names. Some environments store this as GOOGLE_AI_API_KEY.
    let geminiKeyResult = await getUserApiKey(supabase, user_id || null, 'google', 'GOOGLE_AI_API_KEY')
    if (!geminiKeyResult.apiKey) {
      geminiKeyResult = await getUserApiKey(supabase, user_id || null, 'google', 'GEMINI_API_KEY')
    }
    if (!geminiKeyResult.apiKey) throw new Error('GOOGLE_AI_API_KEY or GEMINI_API_KEY required')

    function inferProvider(pdfUrl: string): string {
      const u = pdfUrl.toLowerCase()
      if (u.includes('lmctruck') || u.includes('/lmc') || u.includes('cccomplete.pdf')) return 'LMC'
      if (u.includes('scottdrake') || u.includes('scott drake') || u.includes('scottdrakecatalog') || u.includes('scottdrakecatalog_mustang') || u.includes('scottdrakecatalog_mustang.pdf') || u.includes('scottdrakecatalog_mustang')) return 'Scott Drake'
      if (u.includes('mustang') && u.includes('drake')) return 'Scott Drake'
      return 'Unknown'
    }

    // Get or create catalog source
    let catalogId = document_id
    if (document_id) {
      // If document_id provided, get or create catalog_sources entry linked to reference_documents
      const { data: existing } = await supabase
        .from('catalog_sources')
        .select('id')
        .eq('pdf_document_id', document_id)
        .single()
      
      if (existing) {
        catalogId = existing.id
      } else {
        // Create catalog source linked to reference_document
        const { data: newCatalog } = await supabase
          .from('catalog_sources')
          .insert({
            name: pdf_url.split('/').pop()?.replace(/%20/g, ' ') || 'Catalog',
            provider: inferProvider(pdf_url),
            base_url: pdf_url,
            pdf_document_id: document_id
          })
          .select()
          .single()
        
        catalogId = newCatalog?.id || document_id
      }
    } else {
      // Legacy: create catalog source without document link
      const { data: existing } = await supabase
        .from('catalog_sources')
        .select('id')
        .eq('base_url', pdf_url)
        .single()
      
      if (existing) {
        catalogId = existing.id
      } else {
        const { data: newCatalog } = await supabase
          .from('catalog_sources')
          .insert({
            name: pdf_url.split('/').pop()?.replace(/%20/g, ' ') || 'Catalog',
            provider: inferProvider(pdf_url),
            base_url: pdf_url
          })
          .select()
          .single()
        
        catalogId = newCatalog?.id
      }
    }

    // Upload PDF to Gemini
    console.log('Uploading to Gemini...')
    const pdfResp = await fetch(pdf_url)
    const pdfBytes = await pdfResp.arrayBuffer()
    const fileUri = await uploadToGeminiFileAPI(pdfBytes, 'application/pdf', geminiKeyResult.apiKey)
    console.log('Uploaded:', fileUri)

    let result
    if (processingMode === 'structure') {
      result = await analyzeStructure(fileUri, geminiKeyResult.apiKey)
      console.log(`Structure: ${result.total_pages} pages, ${result.sections?.length || 0} sections`)
    } else if (processingMode === 'extract_parts') {
      const start = page_start || 1
      const end = page_end || 50
      result = await extractParts(fileUri, start, end, geminiKeyResult.apiKey, supabase, catalogId)
      console.log(`Extracted ${result.parts?.length || 0} parts from pages ${start}-${end}`)
    }

    return new Response(
      JSON.stringify({ success: true, catalogId, mode: processingMode, result }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    )

  } catch (error) {
    console.error('Error:', error)
    return new Response(
      JSON.stringify({ error: 'reference_document_index_failed' }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    )
  }
})

async function uploadToGeminiFileAPI(data: ArrayBuffer, mimeType: string, apiKey: string) {
  const initResp = await geminiFetch(`https://generativelanguage.googleapis.com/upload/v1beta/files?key=${apiKey}`, {
    method: 'POST',
    headers: {
      'X-Goog-Upload-Protocol': 'resumable',
      'X-Goog-Upload-Command': 'start',
      'X-Goog-Upload-Header-Content-Length': data.byteLength.toString(),
      'X-Goog-Upload-Header-Content-Type': mimeType,
      'Content-Type': 'application/json'
    },
    body: JSON.stringify({ file: { display_name: 'catalog' } })
  }, 'index-reference-document')
  
  const uploadUrl = initResp.headers.get('x-goog-upload-url')
  if (!uploadUrl) throw new Error('No upload URL from Gemini')

  const uploadResp = await fetch(uploadUrl, {
    method: 'POST',
    headers: {
      'X-Goog-Upload-Protocol': 'resumable',
      'X-Goog-Upload-Command': 'upload, finalize',
      'X-Goog-Upload-Offset': '0',
      'Content-Length': data.byteLength.toString()
    },
    body: data
  })

  if (!uploadResp.ok) throw new Error(`Upload failed: ${uploadResp.status}`)
  
  const fileData = await uploadResp.json()
  return fileData.file.uri
}

async function analyzeStructure(fileUri: string, apiKey: string) {
  const prompt = `Analyze this automotive parts catalog.
  
Extract:
1. Total page count
2. Table of contents (sections with page ranges)
3. Vehicle coverage (years/models)
4. Document type (parts catalog, service manual, etc.)

Return JSON:
{
  "total_pages": number,
  "title": "string",
  "vehicle_coverage": ["1973-1987 Chevy/GMC Trucks"],
  "sections": [
    {"name": "Exterior Trim", "start_page": 45, "end_page": 120}
  ]
}`

  const response = await geminiFetch(`https://generativelanguage.googleapis.com/v1beta/models/gemini-pro-latest:generateContent?key=${apiKey}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      contents: [{
        role: "user",
        parts: [
          { file_data: { file_uri: fileUri, mime_type: "application/pdf" } },
          { text: prompt }
        ]
      }],
      generationConfig: { response_mime_type: "application/json" }
    })
  }, 'index-reference-document')

  if (!response.ok) throw new Error(`Gemini error: ${response.status}`)
  const data = await response.json()
  return JSON.parse(data.candidates[0].content.parts[0].text)
}

async function extractParts(fileUri: string, pageStart: number, pageEnd: number, apiKey: string, supabase: any, catalogId: string) {
  const prompt = `Extract ALL parts from pages ${pageStart} to ${pageEnd} of this catalog.

For EACH part, extract:
- Part Number (SKU)
- Name/Description
- Price (if visible)
- Compatible Years
- Compatible Models
- Page Number
- Diagram Reference (if any)

Return JSON array:
{
  "parts": [
    {
      "part_number": "38-9630",
      "name": "Bumper Bolt Kit",
      "description": "Chrome bumper mounting bolt kit",
      "price": "24.95",
      "years": "1973-1987",
      "models": ["C10", "K10", "Blazer"],
      "page": 45,
      "diagram_ref": "Fig 3-A"
    }
  ]
}`

  const response = await geminiFetch(`https://generativelanguage.googleapis.com/v1beta/models/gemini-pro-latest:generateContent?key=${apiKey}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      contents: [{
        role: "user",
        parts: [
          { file_data: { file_uri: fileUri, mime_type: "application/pdf" } },
          { text: prompt }
        ]
      }],
      generationConfig: { response_mime_type: "application/json", temperature: 0 }
    })
  }, 'index-reference-document')

  if (!response.ok) throw new Error(`Gemini error: ${response.status}`)
  const data = await response.json()
  const extracted = JSON.parse(data.candidates[0].content.parts[0].text)

  // Store parts
  if (extracted.parts) {
    for (const part of extracted.parts) {
      await supabase.from('catalog_parts').insert({
        catalog_id: catalogId,
        part_number: part.part_number,
        name: part.name,
        description: part.description,
        price_current: part.price ? parseFloat(part.price.replace(/[^0-9.]/g, '')) : null,
        application_data: {
          years: part.years,
          models: part.models,
          page: part.page,
          diagram_ref: part.diagram_ref
        }
      })
    }
  }

  return extracted
}
