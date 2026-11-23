// Display spelling is stored separately. Only an initial infinitive marker is optional.
export function unitIdentityKey(value: string): string {
  return value.normalize('NFC').toLocaleLowerCase('nb-NO').trim()
    .replace(/\s+/g, ' ').replace(/^å /, '');
}
