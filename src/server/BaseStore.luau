-- Мост между сохранением (server/Persistence) и стройкой (server/Buildings): Buildings
-- вписывает сюда свои функции, Persistence их вызывает. Сам модуль данных не хранит.

export type Saved = { [string]: any }

local BaseStore = {}

-- Все детали, провода и сундуки владельца в виде, пригодном для DataStore (только JSON).
BaseStore.export = nil :: ((owner: number) -> Saved)?
-- Поставить сохранённую базу на этот сервер заново, с новыми номерами деталей.
BaseStore.import = nil :: ((owner: number, data: Saved) -> ())?
-- Убрать базу владельца с сервера без возврата ресурсов: она уже сохранена.
BaseStore.unload = nil :: ((owner: number) -> ())?

return BaseStore
