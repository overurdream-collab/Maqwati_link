import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { encryptOtp, decryptOtp } from '../src/otp_cipher.mjs';

test('OTP cipher preserves stored format and authenticates IV, full tag and payload', () => {
  const key = randomBytes(32);
  const plaintext = 'رمز التحقق: 123456';
  const encoded = encryptOtp(plaintext, key);
  const value = Buffer.from(encoded, 'base64');
  assert.equal(value.length, 28 + Buffer.byteLength(plaintext));
  assert.equal(decryptOtp(encoded, key), plaintext);
  assert.notEqual(encryptOtp(plaintext, key), encoded);
  for (const position of [0, 12, 27, 28]) {
    const corrupted = Buffer.from(value);
    corrupted[position] ^= 1;
    assert.throws(() => decryptOtp(corrupted.toString('base64'), key));
  }
  assert.throws(() => decryptOtp(encoded, randomBytes(32)));
  assert.throws(() => decryptOtp(value.subarray(0, 20).toString('base64'), key));
  assert.throws(() => decryptOtp('not-base64', key));
});
