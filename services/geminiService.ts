
import type { CategoryName, Subcategories } from '../types';
import { decodeParsedTransaction } from '../utils/transactions';
import { todayKey } from '../utils/dates';
import { supabase } from './supabaseClient';

export const parseTransactionText = async (text: string, subcategories: Subcategories, userId: string): Promise<{
    amount: number;
    category: CategoryName;
    subcategory: string;
    note: string;
} | null> => {
    try {
        const { data: { session }, error } = await supabase.auth.getSession();
        if (error || !session || session.user.id !== userId) return null;
        const names = Object.fromEntries(Object.entries(subcategories).map(([category, items]) =>
            [category, items.map(({ name }) => ({ name }))]));
        const response = await fetch('/api/parse-transaction', {
            method: 'POST',
            headers: {
                'Content-Type': 'application/json',
                Authorization: `Bearer ${session.access_token}`,
            },
            // The handler runs on a UTC server, so it can't work out the user's
            // date on its own — send ours.
            body: JSON.stringify({ text, subcategories: names, today: todayKey() })
        });

        if (!response.ok) return null;

        const parsedData: unknown = await response.json();
        return decodeParsedTransaction(parsedData);
    } catch {
        return null;
    }
};
