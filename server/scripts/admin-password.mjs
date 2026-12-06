import { hashAdminPassword } from '../src/admin/auth.mjs';
// Read from stdin, never a command argument or a committed configuration file.
let password = '';
for await (const chunk of process.stdin) {
  password += chunk;
  if (password.length > 256) throw new Error('Input too long');
}
console.log(hashAdminPassword(password.replace(/\r?\n$/, '')));
