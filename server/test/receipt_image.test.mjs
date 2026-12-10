import test from 'node:test';
import assert from 'node:assert/strict';
import {assertReceiptImage} from '../src/receipt_image.mjs';
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+yDZsAAAAASUVORK5CYII=','base64');
test('financial proof validates raster dimensions while preserving original bytes; malformed, oversized or mismatched images are rejected',async()=>{
 const original=Buffer.from(png);await assertReceiptImage({bytes:png,mime:'image/png'});assert.deepEqual(png,original);
 const huge=Buffer.from(png);huge.writeUInt32BE(100000,16);huge.writeUInt32BE(100000,20);
 for(const value of [{bytes:huge,mime:'image/png'},{bytes:Buffer.from([137,80,78,71,13,10,26,10,0,0,0,0]),mime:'image/png'},{bytes:png,mime:'image/jpeg'}])await assert.rejects(()=>assertReceiptImage(value),{status:422});
});
