import 'dotenv/config';
import readline from 'node:readline/promises';
import { stdin as input, stdout as output } from 'node:process';
import { createClient } from '@supabase/supabase-js';

async function main() {
  const supabaseUrl = process.env.SUPABASE_URL;
  const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;

  if (!supabaseUrl || !serviceRoleKey) {
    console.error('Error: SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be configured in your environment.');
    process.exit(1);
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  // Ensure no Administrator exists yet
  const { data: existingAdmins, error: checkError } = await supabase
    .from('employees')
    .select('id, email')
    .eq('role', 'Administrator')
    .limit(1);

  if (checkError) {
    console.error('Failed to query employees table. Have you applied 001_tcems_phase1_schema.sql?', checkError.message);
    process.exit(1);
  }

  if (existingAdmins && existingAdmins.length > 0) {
    console.error(`Bootstrap locked: an Administrator already exists (${existingAdmins[0].email}).`);
    console.error('New accounts must be registered by an authenticated Administrator inside TCEMS.');
    process.exit(1);
  }

  // Ensure default department exists
  const { data: dept, error: deptError } = await supabase
    .from('departments')
    .select('id, name')
    .eq('code', 'IT-SYS')
    .single();

  if (deptError || !dept) {
    console.error('Information Systems department (IT-SYS) not found. Run the schema migration first.');
    process.exit(1);
  }

  const rl = readline.createInterface({ input, output });
  try {
    console.log('\n=== T-Connect Equipment Management System (TCEMS) ===');
    console.log('Secure First Administrator Provisioning\n');

    const fullName = (await rl.question('Full Name (e.g. Elena Vance): ')).trim();
    const email = (await rl.question('Corporate Email: ')).trim().toLowerCase();
    const employeeCode = (await rl.question('Employee ID (e.g. TC-1001): ')).trim().toUpperCase();
    const jobTitle = (await rl.question('Job Title (default: Systems Administrator): ')).trim() || 'Systems Administrator';
    const password = (await rl.question('Initial Strong Password (min 12 chars): ')).trim();

    if (!fullName || !email || !employeeCode || password.length < 12) {
      console.error('\nValidation failed: provide valid details and a password of at least 12 characters.');
      process.exit(1);
    }

    const { data: authUser, error: authError } = await supabase.auth.admin.createUser({
      email,
      password,
      email_confirm: true,
      user_metadata: { full_name: fullName },
    });

    if (authError || !authUser.user) {
      console.error('\nFailed to create Supabase Auth user:', authError?.message);
      process.exit(1);
    }

    const { error: profileError } = await supabase.from('employees').insert({
      id: authUser.user.id,
      employee_code: employeeCode,
      email,
      full_name: fullName,
      job_title: jobTitle,
      role: 'Administrator',
      department_id: dept.id,
      status: 'active',
      created_by: authUser.user.id,
    });

    if (profileError) {
      await supabase.auth.admin.deleteUser(authUser.user.id);
      console.error('\nFailed to create employee record:', profileError.message);
      process.exit(1);
    }

    console.log(`\nFirst Administrator provisioned successfully for ${email} (${employeeCode}).`);
    console.log('You may now sign in at the TCEMS login page.\n');
  } finally {
    rl.close();
  }
}

main();
