import { supabase } from '../../lib/supabase';
import type { Vehicle } from '../../types';
import { VEHICLE_CARD_COLUMNS } from '../../components/vehicles/vehicleCardColumns';
import { VEHICLE_IMAGE_COLUMNS_WITHOUT_SCAN, VEHICLE_IMAGES_READ } from '../../lib/vehicleImageColumns';

// One vehicles row as the caller may see it: hidden rows read as null, the owner's purchase facts as
// null unless the caller is the owner. A select('*') or returning '*' on vehicles is not granted.
const readRow = async (id: string) => {
  const { data, error } = await supabase.rpc('vehicle_row_read', { p_vehicle_id: id });
  if (error) throw error;
  if (!data) throw new Error('Vehicle not found');
  return data as Record<string, any>;
};

export const vehicleService = {
  /**
   * Get a single vehicle by ID
   */
  getById: async (id: string) => {
    // Fetch vehicle and images separately to avoid PostgREST ambiguity (vehicle_id + suggested_vehicle_id)
    const vehicle = await readRow(id);

    // Fetch images separately
    const { data: images, error: imagesError } = await supabase
      .from(VEHICLE_IMAGES_READ)
      .select(VEHICLE_IMAGE_COLUMNS_WITHOUT_SCAN)
      .eq('vehicle_id', id);

    if (imagesError) throw imagesError;
    
    // Transform images to standard format if needed
    const transformedImages = (images || []).map((img: any) => ({
      ...img,
      url: img.image_url || img.url
    }));

    return {
      ...vehicle,
      images: transformedImages
    } as Vehicle;
  },

  /**
   * Create a new vehicle
   */
  create: async (vehicleData: Partial<Vehicle>) => {
    const { data, error } = await supabase
      .from('vehicles')
      .insert([vehicleData])
      .select('id')
      .single();

    if (error) throw error;
    return (await readRow(data.id)) as Vehicle;
  },

  /**
   * Update an existing vehicle
   */
  update: async (id: string, updates: Partial<Vehicle>) => {
    const { error } = await supabase
      .from('vehicles')
      .update(updates)
      .eq('id', id)
      .select('id')
      .single();

    if (error) throw error;
    return (await readRow(id)) as Vehicle;
  },

  /**
   * Archive a vehicle (soft delete)
   */
  archive: async (id: string) => {
    const { error } = await supabase
      .from('vehicles')
      .update({ status: 'archived' })
      .eq('id', id);

    if (error) throw error;
    return true;
  },

  /**
   * Get all vehicles for the current user (or public ones)
   */
  list: async (userId?: string) => {
    // Fetch vehicles and images separately to avoid PostgREST ambiguity
    let vehicleQuery = supabase
      .from('vehicles')
      .select(VEHICLE_CARD_COLUMNS)
      .order('created_at', { ascending: false });

      
    if (userId) {
      vehicleQuery = vehicleQuery.eq('user_id', userId);
    }

    const { data: vehicles, error: vehiclesError } = await vehicleQuery;

    if (vehiclesError) throw vehiclesError;
    
    if (!vehicles || vehicles.length === 0) {
      return [] as Vehicle[];
    }
    
    // Fetch images for all vehicles
    const vehicleIds = vehicles.map(v => v.id);
    const { data: images, error: imagesError } = await supabase
      .from(VEHICLE_IMAGES_READ)
      .select(VEHICLE_IMAGE_COLUMNS_WITHOUT_SCAN)
      .in('vehicle_id', vehicleIds);

    if (imagesError) throw imagesError;
    
    // Group images by vehicle_id
    const imagesByVehicle = new Map<string, any[]>();
    ((images || []) as any[]).forEach(img => {
      if (!imagesByVehicle.has(img.vehicle_id)) {
        imagesByVehicle.set(img.vehicle_id, []);
      }
      imagesByVehicle.get(img.vehicle_id)!.push(img);
    });
    
    // Attach images to vehicles
    return vehicles.map(vehicle => ({
      ...vehicle,
      images: imagesByVehicle.get(vehicle.id) || []
    })) as unknown as Vehicle[];

  }
};

