export function getUserNames(users) {
  const list = users ?? [];
  return list.map((user) => user.name);
}
