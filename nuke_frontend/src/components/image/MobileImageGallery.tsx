import React, { useState, useEffect, useRef } from 'react';
import { createPortal } from 'react-dom';
import { supabase } from '../../lib/supabase';

interface MobileImageGalleryProps {
  vehicleId: string | undefined;
  leadImageUrl: string | null;
  onClose: () => void;
  initialPhotoIntent?: (id: string) => void;
  beginPhotoIntent?: () => ((id: string) => void) | undefined;
}

interface VehicleImage {
  id: string;
  image_url: string;
  large_url?: string;
  caption?: string;
  angle_tag?: string;
  created_at: string;
}

const MobileImageGallery: React.FC<MobileImageGalleryProps> = ({ vehicleId, leadImageUrl, onClose, initialPhotoIntent, beginPhotoIntent }) => {
  const [images, setImages] = useState<VehicleImage[]>([]);
  const [readState, setReadState] = useState<'pending' | 'ready' | 'unavailable'>(vehicleId ? 'pending' : 'unavailable');
  const [selection, setSelection] = useState<{ index: number; recordLoad?: (id: string) => void }>({ index: 0 });
  const currentIndex = selection.index;
  const [touchStartX, setTouchStartX] = useState<number | null>(null);
  const [touchStartY, setTouchStartY] = useState<number | null>(null);
  const [touchEndX, setTouchEndX] = useState<number | null>(null);
  const [touchEndY, setTouchEndY] = useState<number | null>(null);
  const containerRef = useRef<HTMLDivElement>(null);

  const minSwipeDistance = 50;

  useEffect(() => {
    let cancelled = false;
    if (vehicleId) {
      loadImages(vehicleId, () => cancelled);
    }
    return () => { cancelled = true; };
  }, [vehicleId]);

  const loadImages = async (vehicleId: string, isCancelled: () => boolean) => {
    const { data, error } = await supabase
      .from('vehicle_images')
      .select('id, image_url, large_url, caption, angle_tag, created_at')
      .eq('vehicle_id', vehicleId)
      .order('is_primary', { ascending: false })
      // Capture time, not ingestion time — backfilled photos get created_at=now.
      .order('taken_at', { ascending: false, nullsFirst: false })
      .order('created_at', { ascending: false });

    if (isCancelled()) return;
    if (error || !Array.isArray(data)) {
      setReadState('unavailable');
      return;
    }
    setReadState('ready');
    if (!error && data) {
      setImages(data);
      // Find index of lead image
      const leadIndex = data.findIndex(img => img.image_url === leadImageUrl || img.large_url === leadImageUrl);
      if (leadIndex >= 0) {
        setSelection({ index: leadIndex, recordLoad: initialPhotoIntent });
      }
    }
  };

  const onTouchStart = (e: React.TouchEvent) => {
    setTouchEndX(null);
    setTouchEndY(null);
    setTouchStartX(e.targetTouches[0].clientX);
    setTouchStartY(e.targetTouches[0].clientY);
  };

  const onTouchMove = (e: React.TouchEvent) => {
    setTouchEndX(e.targetTouches[0].clientX);
    setTouchEndY(e.targetTouches[0].clientY);
  };

  const onTouchEnd = () => {
    if (touchStartX === null || touchStartY === null || touchEndX === null || touchEndY === null) return;
    
    const distanceX = touchStartX - touchEndX;
    const distanceY = touchStartY - touchEndY;
    const isHorizontalSwipe = Math.abs(distanceX) > Math.abs(distanceY);
    const isVerticalSwipe = !isHorizontalSwipe;

    if (isHorizontalSwipe && Math.abs(distanceX) > minSwipeDistance) {
      // Swipe left = next, swipe right = previous
      if (distanceX > 0) {
        handleNext();
      } else {
        handlePrevious();
      }
    } else if (isVerticalSwipe && Math.abs(distanceY) > minSwipeDistance) {
      // Swipe down to close
      if (distanceY < 0) {
        onClose();
      }
    }
  };

  const navigate = (direction: -1 | 1) => {
    if (images.length < 2) return;
    setSelection({ index: (currentIndex + direction + images.length) % images.length, recordLoad: beginPhotoIntent?.() });
  };
  const handlePrevious = () => navigate(-1);
  const handleNext = () => navigate(1);

  const currentImage = images[currentIndex];
  const imageUrl = currentImage?.image_url || leadImageUrl || undefined;

  return createPortal(
    <div
      role="dialog" aria-modal="true" aria-label="Vehicle photo gallery"
      ref={containerRef}
      onTouchStart={onTouchStart}
      onTouchMove={onTouchMove}
      onTouchEnd={onTouchEnd}
      style={{
        position: 'fixed',
        top: 0,
        left: 0,
        right: 0,
        bottom: 0,
        backgroundColor: 'var(--text)',
        zIndex: 10050,
        display: 'flex',
        flexDirection: 'column',
        overflow: 'hidden'
      }}
    >
      {/* Header */}
      <div
        style={{
          position: 'absolute',
          top: 0,
          left: 0,
          right: 0,
          padding: 'var(--space-3)',
          background: 'rgba(0,0,0,0.6)',
          zIndex: 10,
          display: 'flex',
          justifyContent: 'space-between',
          alignItems: 'center'
        }}
      >
        <div style={{ color: 'var(--surface-elevated)', fontSize: '13px' }}>
          {images.length > 0 ? `${currentIndex + 1} / ${images.length}` :
            readState === 'pending' ? 'Reading gallery…' :
              readState === 'unavailable' ? 'Gallery could not be read.' : 'No additional photos in this read.'}
        </div>
        <button
          aria-label="Close photo gallery"
          onClick={onClose}
          style={{
            background: 'transparent',
            border: 'none',
            color: 'var(--surface-elevated)',
            fontSize: '24px',
            cursor: 'pointer',
            padding: 'var(--space-2)',
            minWidth: '44px',
            minHeight: '44px'
          }}
        >
          ×
        </button>
      </div>

      {/* Main Image */}
      <div
        style={{
          flex: 1,
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'center',
          position: 'relative',
          overflow: 'hidden'
        }}
      >
        <img
          key={currentImage?.id || 'unresolved-lead'}
          src={imageUrl}
          onLoad={event => {
            if (currentImage?.image_url && event.currentTarget.naturalWidth > 0) selection.recordLoad?.(currentImage.id);
          }}
          alt={currentImage?.caption || 'Vehicle image'}
          style={{
            maxWidth: '100%',
            maxHeight: '100%',
            objectFit: 'contain'
          }}
        />

        {/* Navigation Arrows */}
        {images.length > 1 && (
          <>
            <button
              aria-label="Previous photo"
              onClick={handlePrevious}
              style={{
                position: 'absolute',
                left: 'var(--space-3)',
                top: '50%',
                transform: 'translateY(-50%)',
                background: 'rgba(0,0,0,0.5)',
                border: 'none',
                color: 'var(--surface-elevated)',
                fontSize: '24px',
                width: '44px',
                height: '44px', cursor: 'pointer',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center'
              }}
            >
              ‹
            </button>
            <button
              aria-label="Next photo"
              onClick={handleNext}
              style={{
                position: 'absolute',
                right: 'var(--space-3)',
                top: '50%',
                transform: 'translateY(-50%)',
                background: 'rgba(0,0,0,0.5)',
                border: 'none',
                color: 'var(--surface-elevated)',
                fontSize: '24px',
                width: '44px',
                height: '44px', cursor: 'pointer',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'center'
              }}
            >
              ›
            </button>
          </>
        )}
      </div>

      {/* Image Info Footer */}
      {currentImage && (
        <div
          style={{
            position: 'absolute',
            bottom: 0,
            left: 0,
            right: 0,
            padding: 'var(--space-4)',
            background: 'rgba(0,0,0,0.6)',
            color: 'var(--surface-elevated)'
          }}
        >
          {currentImage.angle_tag && (
            <div style={{ fontSize: '11px', color: 'var(--text-muted)', marginBottom: 'var(--space-1)' }}>
              {currentImage.angle_tag}
            </div>
          )}
          {currentImage.caption && (
            <div style={{ fontSize: '12px' }}>
              {currentImage.caption}
            </div>
          )}
          <div style={{ fontSize: '9px', color: 'var(--text-muted)', marginTop: 'var(--space-2)' }}>
            RECORD DATE {new Date(currentImage.created_at).toLocaleDateString()} · CAPTURE DATE UNKNOWN
          </div>
          <div
            style={{
              marginTop: 'var(--space-3)',
              textAlign: 'center',
              fontSize: '11px',
              color: 'var(--text-muted)'
            }}
          >
            Swipe down to close • Swipe left/right to navigate
          </div>
        </div>
      )}
    </div>, document.body,
  );
};

export default MobileImageGallery;

