import exifr from 'exifr';

export interface ImageMetadata {
  fileName: string;
  fileSize: number;
  dateTaken?: Date;
  listingCapturedAt?: Date;
  listingSource?: string;
  location?: {
    latitude: number;
    longitude: number;
    address?: string;
  };
  camera?: {
    make: string;
    model: string;
  };
  technical?: {
    iso?: number;
    aperture?: string;
    shutterSpeed?: string;
    focalLength?: string;
  };
  dimensions?: {
    width: number;
    height: number;
  };
}

export async function extractImageMetadata(file: File, signal?: AbortSignal): Promise<ImageMetadata> {
  // A queued upload can span a login change. Keep filenames, EXIF and GPS out of the shared console.
  const diagnostics = signal ? undefined : console;
  const metadata: ImageMetadata = {
    fileName: file.name,
    fileSize: file.size,
  };

  try {
    diagnostics?.log('Extracting EXIF data from:', file.name);
    
    // Extract EXIF data with more comprehensive options
    const exifData = await exifr.parse(file, {
      gps: true,
      pick: [
        'DateTimeOriginal', 'DateTime', 'CreateDate',
        'GPSLatitude', 'GPSLongitude', 'latitude', 'longitude',
        'GPSLatitudeRef', 'GPSLongitudeRef',
        'Make', 'Model', 'ImageWidth', 'ImageHeight',
        'ISO', 'FNumber', 'ExposureTime', 'FocalLength'
      ]
    });

    diagnostics?.log('Raw EXIF data:', exifData);

    if (exifData) {
      // Extract date taken - try multiple fields
      if (exifData.DateTimeOriginal) {
        metadata.dateTaken = new Date(exifData.DateTimeOriginal);
        diagnostics?.log('Found DateTimeOriginal:', metadata.dateTaken);
      } else if (exifData.DateTime) {
        metadata.dateTaken = new Date(exifData.DateTime);
        diagnostics?.log('Found DateTime:', metadata.dateTaken);
      } else if (exifData.CreateDate) {
        metadata.dateTaken = new Date(exifData.CreateDate);
        diagnostics?.log('Found CreateDate:', metadata.dateTaken);
      }

      // Extract GPS coordinates - try multiple field names and handle different formats
      diagnostics?.log('Raw EXIF GPS data:', {
        latitude: exifData.latitude,
        longitude: exifData.longitude,
        GPSLatitude: exifData.GPSLatitude,
        GPSLongitude: exifData.GPSLongitude,
        GPSLatitudeRef: exifData.GPSLatitudeRef,
        GPSLongitudeRef: exifData.GPSLongitudeRef
      });
      
      let lat = exifData.latitude || exifData.GPSLatitude;
      let lon = exifData.longitude || exifData.GPSLongitude;
      
      // Handle GPS reference directions (N/S for latitude, E/W for longitude)
      if (exifData.GPSLatitudeRef === 'S' && lat > 0) {
        lat = -lat;
        diagnostics?.log('Applied South latitude correction:', lat);
      }
      if (exifData.GPSLongitudeRef === 'W' && lon > 0) {
        lon = -lon;
        diagnostics?.log('Applied West longitude correction:', lon);
      }
      
      if (lat && lon) {
        // Validate coordinates are reasonable
        if (typeof lat === 'number' && typeof lon === 'number' && 
            lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180) {
          metadata.location = {
            latitude: lat,
            longitude: lon,
          };
          diagnostics?.log('Final GPS coordinates after processing:', lat, lon);
          
          // Reverse geocode to get city/state (async, don't block)
          reverseGeocode(lat, lon, signal).then(address => {
            if (address) {
              // Parse address into city/state
              const parts = address.split(', ');
              if (parts.length >= 2) {
                metadata.location.city = parts[0];
                metadata.location.state = parts[1];
                metadata.location.address = address;
                diagnostics?.log('Reverse geocoded location:', metadata.location);
                
                // Update database if image already exists (for new uploads, this will be in exifPayload)
                // This is a best-effort update, won't block upload
              }
            }
          }).catch(err => {
            diagnostics?.warn('Reverse geocoding failed (non-blocking):', err);
          });
          
          // Log if coordinates seem unusual for US locations
          if (lat < 24 || lat > 49 || lon > -66 || lon < -125) {
            diagnostics?.warn('GPS coordinates appear to be outside US bounds - photo may have incorrect location data');
            diagnostics?.warn('Expected US bounds: lat 24-49, lon -125 to -66');
          }
        } else {
          diagnostics?.warn('Invalid GPS coordinates found:', lat, lon);
        }
      }

      // Extract camera info
      if (exifData.Make && exifData.Model) {
        metadata.camera = {
          make: exifData.Make,
          model: exifData.Model
        };
        diagnostics?.log('Found camera info:', metadata.camera);
      }

      // Extract technical camera settings - store both raw values AND formatted strings
      const technical: any = {};
      if (exifData.ISO) {
        technical.iso = typeof exifData.ISO === 'number' ? exifData.ISO : parseFloat(exifData.ISO);
        technical.isoFormatted = `ISO ${technical.iso}`;
      }
      if (exifData.FNumber) {
        const fNum = typeof exifData.FNumber === 'number' ? exifData.FNumber : parseFloat(exifData.FNumber);
        technical.fNumber = fNum;
        technical.aperture = `f/${fNum.toFixed(1)}`;
      }
      if (exifData.ExposureTime) {
        const expTime = typeof exifData.ExposureTime === 'number' ? exifData.ExposureTime : parseFloat(exifData.ExposureTime);
        technical.exposureTime = expTime;
        technical.shutterSpeed = expTime < 1 ? `1/${Math.round(1/expTime)}s` : `${expTime}s`;
      }
      if (exifData.FocalLength) {
        const focal = typeof exifData.FocalLength === 'number' ? exifData.FocalLength : parseFloat(exifData.FocalLength);
        technical.focalLength = focal;
        technical.focalLengthFormatted = `${focal}mm`;
      }
      
      if (Object.keys(technical).length > 0) {
        metadata.technical = technical;
        diagnostics?.log('Found technical settings:', metadata.technical);
      }

      // Extract dimensions
      if (exifData.ImageWidth && exifData.ImageHeight) {
        metadata.dimensions = {
          width: exifData.ImageWidth,
          height: exifData.ImageHeight
        };
        diagnostics?.log('Found dimensions:', metadata.dimensions);
      }
    } else {
      diagnostics?.log('No EXIF data found in', file.name);
    }
  } catch (error) {
    diagnostics?.error('Failed to extract EXIF data from', file.name, error);
  }

  diagnostics?.log('Final metadata for', file.name, ':', metadata);
  return metadata;
}

export async function reverseGeocode(latitude: number, longitude: number, signal?: AbortSignal): Promise<string | null> {
  if (signal?.aborted) return null;
  const diagnostics = signal ? undefined : console;
  try {
    diagnostics?.log(`Reverse geocoding: ${latitude}, ${longitude}`);
    
    // Validate coordinates are reasonable for US locations
    if (latitude < 24 || latitude > 49 || longitude > -66 || longitude < -125) {
      diagnostics?.warn('GPS coordinates appear to be outside US bounds:', latitude, longitude);
    }
    
    const response = await fetch(
      `https://api.bigdatacloud.net/data/reverse-geocode-client?latitude=${latitude}&longitude=${longitude}&localityLanguage=en`,
      { signal }
    );
    
    if (response.ok) {
      const data = await response.json();
      diagnostics?.log('Reverse geocode API response:', data);
      
      const parts = [];
      
      // Prefer more specific location names first
      if (data.locality) parts.push(data.locality);
      else if (data.city) parts.push(data.city);
      
      if (data.principalSubdivision) parts.push(data.principalSubdivision);
      if (data.countryName) parts.push(data.countryName);
      
      const result = parts.join(', ') || null;
      diagnostics?.log('Final geocoded address:', result);
      return result;
    } else {
      diagnostics?.error('Reverse geocoding API error:', response.status, response.statusText);
    }
  } catch (error) {
    diagnostics?.warn('Failed to reverse geocode coordinates', error);
  }
  
  return null;
}

export function getEventDateFromImages(images: ImageMetadata[]): Date | null {
  const datesWithImages = images
    .filter(img => img.dateTaken)
    .map(img => img.dateTaken!)
    .sort((a, b) => a.getTime() - b.getTime());

  // Return the earliest date (when the first photo was taken)
  return datesWithImages.length > 0 ? datesWithImages[0] : null;
}

export function getEventLocationFromImages(images: ImageMetadata[]): { latitude: number; longitude: number } | null {
  const locationsWithImages = images.filter(img => img.location);
  
  if (locationsWithImages.length === 0) return null;
  
  // If multiple locations, use the first one (could be enhanced to find most common location)
  return locationsWithImages[0].location!;
}
