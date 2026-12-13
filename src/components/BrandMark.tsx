import React from 'react';
import tconnectLeaf from '../assets/images/tconnect-leaf.png';

interface BrandMarkProps {
  tone?: 'light' | 'dark';
  size?: number;
  logoUrl?: string | null;
  alt?: string;
}

export const BrandMark: React.FC<BrandMarkProps> = ({
  size = 28,
  logoUrl,
  alt = 'Company Logo',
}) => {
  const cleanLogo = (logoUrl || '').trim();
  const isSafeRaster =
    Boolean(cleanLogo) &&
    (/^https:\/\//i.test(cleanLogo) ||
      /^\/assets\/[A-Za-z0-9._/-]+$/i.test(cleanLogo) ||
      /^data:image\/(png|jpe?g|webp);base64,[A-Za-z0-9+/=]+$/i.test(cleanLogo));

  if (isSafeRaster) {
    return (
      <img
        src={cleanLogo}
        alt={alt}
        width={size}
        height={size}
        style={{ width: size, height: size }}
        className="shrink-0 rounded-lg border border-slate-200/60 bg-white object-contain p-0.5"
      />
    );
  }

  return (
    <img
      src={tconnectLeaf}
      alt={alt}
      width={size}
      height={size}
      style={{ width: size, height: size }}
      className="shrink-0 object-contain"
    />
  );
};
