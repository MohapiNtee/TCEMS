import React from 'react';

interface BrandMarkProps {
  tone?: 'light' | 'dark';
  size?: number;
  logoUrl?: string | null;
  alt?: string;
}

export const BrandMark: React.FC<BrandMarkProps> = ({
  tone = 'light',
  size = 28,
  logoUrl,
  alt = 'Company Logo',
}) => {
  const strokeMain = tone === 'light' ? '#FFFFFF' : '#0F172A';
  const fillAccent = tone === 'light' ? '#3B82F6' : '#2563EB';
  const fillSoft = tone === 'light' ? 'rgba(59, 130, 246, 0.24)' : 'rgba(37, 99, 235, 0.14)';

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
    <svg
      width={size}
      height={size}
      viewBox="0 0 32 32"
      fill="none"
      xmlns="http://www.w3.org/2000/svg"
      aria-hidden="true"
      className="shrink-0"
    >
      <rect x="2" y="2" width="28" height="28" rx="7" fill={fillSoft} stroke={fillAccent} strokeWidth="1.25" />
      <path d="M9 11.5H23M16 11.5V22.5" stroke={strokeMain} strokeWidth="2.1" strokeLinecap="round" />
      <path d="M11.5 16.5L16 22.5L20.5 16.5" stroke={fillAccent} strokeWidth="1.75" strokeLinecap="round" strokeLinejoin="round" />
    </svg>
  );
};
