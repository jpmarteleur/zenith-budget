import { createClient } from '@supabase/supabase-js';

import { supabaseUrl, supabaseAnonKey } from './supabaseProject';

export const supabase = createClient(supabaseUrl, supabaseAnonKey, {
    auth: {
        persistSession: true, 
    },
});
