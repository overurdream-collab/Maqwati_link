import { randomBytes, createCipheriv, createDecipheriv } from 'node:crypto';

// Wire format remains IV(12) || authentication tag(16) || UTF-8 ciphertext.
export function encryptOtp(plaintext, key) {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv, { authTagLength: 16 });
  const body = Buffer.concat([cipher.update(plaintext, 'utf8'), cipher.final()]);
  return Buffer.concat([iv, cipher.getAuthTag(), body]).toString('base64');
}

export function decryptOtp(encoded, key) {
  if (typeof encoded !== 'string' || encoded.length % 4 !== 0 ||
      !/^[A-Za-z0-9+/]+={0,2}$/.test(encoded)) throw new Error('Invalid OTP ciphertext');
  const value = Buffer.from(encoded, 'base64');
  if (value.length < 29) throw new Error('Invalid OTP ciphertext');
  const decipher = createDecipheriv('aes-256-gcm', key, value.subarray(0, 12), {
    authTagLength: 16,
  });
  decipher.setAuthTag(value.subarray(12, 28));
  return Buffer.concat([decipher.update(value.subarray(28)), decipher.final()]).toString('utf8');
}
