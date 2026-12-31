import "jsr:@supabase/functions-js/edge-runtime.d.ts"
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'
import { writeObservation } from "../_shared/observationWriter.ts"
import { decodeVin } from "../_shared/vin-decoder.ts"
import { isServiceCaller, requireWriteAuth } from "../_shared/writeGuard.ts";
import { projectSecretKey } from "../_shared/supabaseKeys.ts";

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
}

Deno.serve(async (req) => {
  // Writes are never anonymous: service key, signed-in user, or nothing (P0.2, 2026-09-27).
  const denied = await requireWriteAuth(req);
  if (denied) return denied;
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders })
  }

  try {
    // Require the service role, judged as writeGuard judges it: the gateway hands functions a minted
    // JWT for a secret key, so the bearer no longer equals an env key (2026-10-14)
    if (!(await isServiceCaller(req))) {
      return new Response(
        JSON.stringify({ error: 'Authentication required' }),
        { status: 401, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }

    let body: any
    try {
      body = await req.json()
    } catch {
      return new Response(
        JSON.stringify({ error: 'Invalid JSON body' }),
        { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
      )
    }
    const { vehicle_id, vin } = body

    if (!vehicle_id || !vin) {
      throw new Error('Missing vehicle_id or vin')
    }

    console.log(`Decoding VIN ${vin} for vehicle ${vehicle_id}`)

    // NHTSA's VPIC does not decode pre-1981 VINs. Those decode by the cited GM chart and land as one
    // specification observation (source gm_vin_chart); the vehicles row is never written here.
    const local = decodeVin(String(vin))
    if (local.is_pre_1981) {
      if (!local.rule_source || local.year == null) {
        return new Response(JSON.stringify({ success: false, vin, reason: 'pre-1981 VIN outside the cited chart' }),
          { status: 422, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })
      }
      const fields: Record<string, unknown> = {
        vin, year: local.year, make: local.make, model: local.model, series: local.series, series_code: local.series_code,
        body_style: local.body_style, factory_engine_code: local.engine_code, factory_engine: local.engine_size,
        factory_engine_rule_source: local.engine_rule_source,
        assembly_plant_code: local.plant, assembly_plant: local.plant_name, serial_number: local.serial_number,
        decode_rule: 'gm_1972_1980_car_vin_v1',
      }
      for (const key of Object.keys(fields)) if (fields[key] == null) delete fields[key]
      const writer = createClient(Deno.env.get('SUPABASE_URL') ?? '', projectSecretKey() ?? '', { auth: { persistSession: false } })
      const written = await writeObservation(writer, { writer: "decode-vin-and-update",
        vehicleId: vehicle_id,
        source: { platform: 'gm_vin_chart', url: local.rule_source, trustScore: 0.9 },
        fields,
        observationKind: 'specification',
        extractionMethod: 'vin_decode_gm_chart_v1',
      })
      return new Response(JSON.stringify({ success: written.errors.length === 0, vin, decoder: 'gm_vin_chart', observation_id: written.observationId ?? null,
        duplicate: written.duplicate ?? false, errors: written.errors, fields }),
        { status: written.errors.length ? 500 : 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } })
    }

    // Call NHTSA VPIC API
    const nhtsaResponse = await fetch(
      `https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVin/${encodeURIComponent(vin)}?format=json`,
      { signal: AbortSignal.timeout(15000) }
    )

    if (!nhtsaResponse.ok) {
      throw new Error(`NHTSA API error: ${nhtsaResponse.status}`)
    }

    const nhtsaData = await nhtsaResponse.json()
    const results = nhtsaData.Results || []

    // Parse relevant fields from NHTSA response
    const getValue = (variableId: number): string | null => {
      const result = results.find((r: any) => r.VariableId === variableId)
      return result?.Value || null
    }

    const decoded: any = {}
    
    // Basic info
    if (getValue(26)) decoded.make = getValue(26) // Make
    if (getValue(28)) {
      let model = getValue(28)
      // Normalize NHTSA's redundant model names
      // "C/K 30 Series K30" → "K30"
      // "C/K 10 Series C10" → "C10"
      if (model?.includes('C/K') && model?.includes('Series')) {
        const seriesMatch = model.match(/(C|K)\d{2,4}/)
        if (seriesMatch) {
          model = seriesMatch[0] // Extract just "K30", "C10", etc.
        }
      }
      decoded.model = model
    }
    if (getValue(29)) decoded.year = parseInt(getValue(29) || '', 10) // Model Year
    if (getValue(109)) decoded.trim = getValue(109) // Trim
    
    // Engine — CORRECT NHTSA Variable IDs (verified against actual API)
    // VarID  9 = Engine Number of Cylinders
    // VarID 13 = Displacement (L)
    // VarID 11 = Displacement (CC)
    // VarID 64 = Engine Configuration ("V-Shaped", "In-Line", etc.)
    // VarID 24 = Fuel Type - Primary
    // VarID 37 = Transmission Style
    // VarID 63 = Transmission Speeds
    // VarID 15 = Drive Type
    const engineConfig = getValue(64) // Engine Configuration: "V-Shaped", "In-Line", "Flat"
    const displacementL = getValue(13) // Displacement (L): "6.7", "3.6"
    const cylinders = getValue(9) // Engine Number of Cylinders: "8", "6"

    // Map NHTSA config names to common abbreviations
    const configMap: Record<string, string> = {
      'V-Shaped': 'V', 'In-Line': 'I', 'Flat': 'Flat-',
      'Horizontally Opposed': 'Flat-', 'W-Shaped': 'W', 'Rotary': 'Rotary'
    }
    const configShort = engineConfig ? (configMap[engineConfig] || engineConfig) : null

    if (displacementL && cylinders && configShort) {
      const prefix = configShort.endsWith('-') ? configShort : configShort
      decoded.engine_size = `${parseFloat(displacementL).toFixed(1)}L ${prefix}${cylinders}`
    } else if (displacementL && cylinders) {
      decoded.engine_size = `${parseFloat(displacementL).toFixed(1)}L ${cylinders}-cyl`
    } else if (displacementL) {
      decoded.engine_size = `${parseFloat(displacementL).toFixed(1)}L`
    } else if (engineConfig && cylinders) {
      decoded.engine_size = `${configShort}${cylinders}`
    }

    if (displacementL) decoded.displacement = displacementL
    if (cylinders) decoded.engine_cylinders = parseInt(cylinders, 10)
    if (getValue(24)) decoded.fuel_type = getValue(24)?.toLowerCase() // Fuel Type - Primary

    // Drivetrain
    if (getValue(37)) decoded.transmission = getValue(37)?.toLowerCase() // Transmission Style
    const transmissionSpeeds = getValue(63) // Transmission Speeds
    if (decoded.transmission && transmissionSpeeds) {
      decoded.transmission = `${transmissionSpeeds}-speed ${decoded.transmission}`
    }
    if (getValue(15)) decoded.drivetrain = getValue(15) // Drive Type
    
    // Body
    if (getValue(5)) {
      let bodyStyle = getValue(5)
      
      // Normalize NHTSA's weird classifications
      // NHTSA calls Blazer/Jimmy/Bronco "Minivan" or "Sport Utility Vehicle (SUV)/Multi-Purpose Vehicle (MPV)"
      if (bodyStyle?.includes('Minivan') || bodyStyle?.includes('MPV')) {
        // Check if it's actually a truck-based SUV
        const modelLower = (decoded.model || '').toLowerCase()
        const makeLower = (decoded.make || '').toLowerCase()
        if (modelLower.includes('blazer') || modelLower.includes('jimmy') || 
            modelLower.includes('bronco') || modelLower.includes('ramcharger') ||
            modelLower.includes('suburban') || modelLower.includes('tahoe') ||
            modelLower.includes('yukon') || modelLower.includes('wagoneer')) {
          bodyStyle = 'SUV'
        }
      }
      
      // Simplify long NHTSA descriptions
      if (bodyStyle?.includes('Sport Utility')) bodyStyle = 'SUV'
      if (bodyStyle?.includes('Pickup')) bodyStyle = 'Truck'
      if (bodyStyle?.includes('Sedan')) bodyStyle = 'Sedan'
      if (bodyStyle?.includes('Coupe')) bodyStyle = 'Coupe'
      
      decoded.body_style = bodyStyle
    }
    if (getValue(14)) decoded.doors = parseInt(getValue(14) || '', 10) // Doors

    // Other specs (correct NHTSA Variable IDs)
    if (getValue(27)) decoded.manufacturer = getValue(27) // Manufacturer Name
    if (getValue(31)) decoded.plant_city = getValue(31) // Plant City
    if (getValue(75)) decoded.plant_country = getValue(75) // Plant Country

    console.log('Decoded data:', decoded)

    // Initialize Supabase client
    const supabase = createClient(
      Deno.env.get('SUPABASE_URL') ?? '',
      projectSecretKey() ?? '',
      { auth: { persistSession: false } }
    )

    // Get current vehicle data to avoid overwriting user-entered data
    const { data: currentVehicle } = await supabase
      .from('vehicles')
      .select('make, model, year, engine_size, transmission, drivetrain, body_style, doors, fuel_type, data_quality_flags')
      .eq('id', vehicle_id)
      .maybeSingle()

    if (!currentVehicle) {
      throw new Error(`Vehicle not found: ${vehicle_id}`)
    }

    // VIN CROSS-VALIDATION: Detect conflicts between NHTSA data and existing vehicle data
    // If existing fields conflict with VIN decode, flag instead of silently filling
    const conflicts: Record<string, { existing: string, nhtsa: string }> = {}
    const normStr = (s: any) => String(s || '').trim().toLowerCase()

    if (currentVehicle?.make && decoded.make && normStr(currentVehicle.make) !== normStr(decoded.make)) {
      // Allow known aliases (e.g., "Chevrolet" vs "Chevy")
      const makeAliases: Record<string, string[]> = {
        'chevrolet': ['chevy'], 'mercedes-benz': ['mercedes', 'mb'],
        'volkswagen': ['vw'], 'bmw': ['bayerische motoren werke'],
      }
      const existNorm = normStr(currentVehicle.make)
      const nhtsaNorm = normStr(decoded.make)
      const isAlias = Object.entries(makeAliases).some(([canonical, aliases]) =>
        (existNorm === canonical && aliases.includes(nhtsaNorm)) ||
        (nhtsaNorm === canonical && aliases.includes(existNorm))
      )
      if (!isAlias) {
        conflicts.make = { existing: currentVehicle.make, nhtsa: decoded.make }
      }
    }
    if (currentVehicle?.year && decoded.year && currentVehicle.year !== decoded.year) {
      conflicts.year = { existing: String(currentVehicle.year), nhtsa: String(decoded.year) }
    }

    // If conflicts detected, flag the vehicle and do NOT apply conflicting fields
    if (Object.keys(conflicts).length > 0) {
      console.warn(`VIN CONFLICT for vehicle ${vehicle_id}: ${JSON.stringify(conflicts)}`)

      const existingFlags = (currentVehicle?.data_quality_flags && typeof currentVehicle.data_quality_flags === 'object')
        ? currentVehicle.data_quality_flags : {}
      const updatedFlags = {
        ...(existingFlags as any),
        vin_conflicts: {
          vin,
          conflicts,
          flagged_at: new Date().toISOString(),
          nhtsa_decoded: decoded,
        },
      }

      await supabase
        .from('vehicles')
        .update({ data_quality_flags: updatedFlags, updated_at: new Date().toISOString() })
        .eq('id', vehicle_id)

      console.log(`Flagged vehicle ${vehicle_id} with VIN conflicts - not applying conflicting fields`)
    }

    // Only update fields that are empty (don't overwrite existing data)
    // AND skip fields that have conflicts
    const updates: any = {}
    if (!currentVehicle?.make && decoded.make && !conflicts.make) updates.make = decoded.make
    if (!currentVehicle?.model && decoded.model) updates.model = decoded.model
    if (!currentVehicle?.year && decoded.year && !conflicts.year) updates.year = decoded.year
    if (!currentVehicle?.engine_size && decoded.engine_size) updates.engine_size = decoded.engine_size
    if (!currentVehicle?.transmission && decoded.transmission) updates.transmission = decoded.transmission
    if (!currentVehicle?.drivetrain && decoded.drivetrain) updates.drivetrain = decoded.drivetrain
    if (!currentVehicle?.body_style && decoded.body_style) updates.body_style = decoded.body_style
    if (!currentVehicle?.doors && decoded.doors) updates.doors = decoded.doors
    if (!currentVehicle?.fuel_type && decoded.fuel_type) updates.fuel_type = decoded.fuel_type

    // Update vehicle if we have any new data
    if (Object.keys(updates).length > 0) {
      const { error: updateError } = await supabase
        .from('vehicles')
        .update(updates)
        .eq('id', vehicle_id)

      if (updateError) {
        console.error('Vehicle update error:', updateError)
      } else {
        console.log(`Updated ${Object.keys(updates).length} fields from VIN decode`)
      }

      // Create field_sources for decoded fields
      for (const [field, value] of Object.entries(updates)) {
        await supabase
          .from('vehicle_field_sources')
          .insert({
            vehicle_id: vehicle_id,
            field_name: field,
            field_value: String(value),
            source_type: 'ai_scraped',
            source_url: `https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVin/${vin}`,
            confidence_score: 95,
            extraction_method: 'vin_decode',
            metadata: {
              source: 'NHTSA VPIC',
              vin: vin,
              decoded_at: new Date().toISOString()
            }
          })
          .then(() => console.log(`Field source created: ${field}`))
          .catch(err => console.warn(`Field source error for ${field}:`, err.message))
      }
    } else {
      console.log('No empty fields to update - vehicle already has complete data')
    }

    // Fire-and-forget observation write for VIN decode data
    {
      const obsFields: Record<string, any> = { ...decoded };
      if (vin) obsFields.vin = vin;
      writeObservation(supabase, { writer: "decode-vin-and-update",
        vehicleId: vehicle_id,
        source: { platform: "nhtsa", url: `https://vpic.nhtsa.dot.gov/api/vehicles/DecodeVin/${vin}`, trustScore: 0.95 },
        fields: obsFields,
        observationKind: "specification",
        extractionMethod: "vin_decode",
      }).catch((e: any) => console.warn(`[VIN-DECODE] observationWriter error for ${vehicle_id}: ${e?.message}`));
    }

    return new Response(
      JSON.stringify({
        success: true,
        vin,
        decoded_fields: Object.keys(updates),
        conflicts: Object.keys(conflicts).length > 0 ? conflicts : undefined,
        message: Object.keys(conflicts).length > 0
          ? `Decoded ${Object.keys(updates).length} fields, ${Object.keys(conflicts).length} conflicts flagged`
          : `Decoded ${Object.keys(updates).length} fields`
      }),
      { headers: { ...corsHeaders, 'Content-Type': 'application/json' } }
    )

  } catch (error: any) {
    console.error('VIN decode error:', error)
    return new Response(
      JSON.stringify({
        success: false,
        error: error instanceof Error ? error.message : String(error)
      }),
      { 
        headers: { ...corsHeaders, 'Content-Type': 'application/json' }, 
        status: 500 
      }
    )
  }
})

