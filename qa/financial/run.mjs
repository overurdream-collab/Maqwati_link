// Owns the disposable fixture lifecycle; always begins with empty synthetic data.
import {spawn} from 'node:child_process';
import {once} from 'node:events';
const fixture=spawn(process.execPath,['qa/financial/serve.mjs'],{
  env:{...process.env,FINANCIAL_UI_PORT:'0'},stdio:['ignore','pipe','inherit'],
});
let output='';
try {
 const origin=await new Promise((resolve,reject)=>{
  const timer=setTimeout(()=>reject(new Error('Isolated UI fixture startup timed out')),60000);
  fixture.stdout.on('data',data=>{output+=data.toString();process.stdout.write(data);const port=output.match(/UI fixture ready on loopback port (\d+)/)?.[1];if(port){clearTimeout(timer);resolve('http://127.0.0.1:'+port);}});
  fixture.once('exit',code=>{clearTimeout(timer);reject(new Error('Fixture exited: '+code));});
 });
 const suites=new Map([
  ['ui','qa/ui/smoke.mjs'],
  ['merchant-account','qa/financial/merchant-account.mjs'],
  ['home-currencies','qa/ui/home-currencies.mjs'],
  ['home-queues','qa/ui/home-queues.mjs'],
  ['booking-arrivals','qa/ui/booking-arrivals.mjs'],
  ['storefront-media','qa/ui/storefront-media.mjs'],
  ['booking-fulfillment','qa/ui/booking-fulfillment.mjs'],
  ['movement-report','qa/ui/movement-report.mjs'],
  ['settings','qa/ui/settings.mjs'],
 ]);
 const test=spawn(process.execPath,[suites.get(process.env.FINANCIAL_UI_SUITE)??'qa/financial/smoke.mjs'],{env:{...process.env,FINANCIAL_UI_ORIGIN:origin},stdio:'inherit'});
 const [code]=await once(test,'exit');
 if(code!==0)throw new Error('Isolated browser checks failed');
} finally {
 if(fixture.exitCode===null){fixture.kill('SIGTERM');await once(fixture,'exit');}
}
