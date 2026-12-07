import {assertReceiptImage} from './receipt_image.mjs';
import {createHash} from 'node:crypto';
import {ApiError,assertText,uuid} from './validation.mjs';
import {receipt} from './subscriptions.mjs';
import {operationReadScope} from './actor_context.mjs';
export async function paymentEvidence(body,type){
 const keys=['payment_method','payment_wallet','payment_reference','payment_receipt_base64','payment_receipt_mime'];
 if(!keys.some(k=>body[k]!=null&&body[k]!==''))return null;
 if(type!=='payment')throw new ApiError(422,'invalid_input','بيانات التحويل خاصة بالتسديدات فقط.');
 const value={method:body.payment_method?assertText(body.payment_method,'payment_method',160):null,wallet:body.payment_wallet?assertText(body.payment_wallet,'payment_wallet',160):null,reference:body.payment_reference?assertText(body.payment_reference,'payment_reference',160):null};
 if(body.payment_receipt_base64!=null){const image=receipt({receipt_base64:body.payment_receipt_base64,receipt_mime:body.payment_receipt_mime});await assertReceiptImage(image);value.data=image.bytes;value.mime=image.mime;value.sha256=createHash('sha256').update(image.bytes).digest('hex');}
 else if(body.payment_receipt_mime)throw new ApiError(422,'invalid_input','بيانات صورة التحويل غير مكتملة.');
 return value;
}
export async function savePaymentEvidence(db,id,value){if(!value)return;await db.query('INSERT INTO financial_payment_evidence(operation_id,method,wallet,reference,mime,data,sha256) VALUES($1,$2,$3,$4,$5,$6,$7)',[id,value.method,value.wallet,value.reference,value.mime??null,value.data??null,value.sha256??null]);}
export async function readPaymentEvidence(store,actor,relationshipId,operationId){
 return store.tx(async db=>{
  await store.ledger.relationship(db,actor,relationshipId);
  const view=operationReadScope();
  const row=(await db.query(`SELECT e.method,e.wallet,e.reference,e.mime,e.data FROM financial_payment_evidence e JOIN relationship_operations o ON o.id=e.operation_id WHERE o.id=$1 AND o.relationship_id=$2 AND ($3::text IS NULL OR ($4::boolean AND o.executed_by=$3) OR ($5::boolean AND o.status='pending'))`,[uuid(operationId,'operation_id'),relationshipId,view.actor,view.own,view.pending])).rows[0];
  if(!row)throw new ApiError(404,'not_found','لا يوجد إشعار متاح لهذه العملية.');
  const {data,...info}=row;return {...info,receipt_base64:data?.toString('base64')??null};
 });
}
