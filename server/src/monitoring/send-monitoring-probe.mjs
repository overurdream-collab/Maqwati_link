import {sendTelegram} from './telegram.mjs';

// Explicit operator command; never executed automatically at startup or in CI.
await sendTelegram({
  token:process.env.TELEGRAM_MONITOR_BOT_TOKEN,
  chatId:process.env.TELEGRAM_MONITOR_CHAT_ID,
  text:'مقوتي لينك — اختبار قناة التنبيهات. هذه رسالة تشغيلية اصطناعية لا تحتوي على بيانات عملاء أو قيود مالية.',
});
console.log('Monitoring test alert accepted by Telegram; verify the configured destination.');
