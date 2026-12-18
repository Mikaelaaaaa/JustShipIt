## 1. Sub-changes（依 depends-on 順序）

- [x] 1.1 `doc-read-ancestry`：文件的讀取分支：祖先比對、遇限制存取資料夾停、文件版機密／極機密擋、公司區成員腿、個人區沒有組織管理員例外；calculator 與差分同步。（F6-1、F6-3、F6-4、F6-5）
  - 驗收：specs/knowledge-doc-read-ancestry/spec.md
  - 測試：apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts；packages/db/src/queries/__tests__/acl-frozen.test.ts；packages/db/src/queries/__tests__/doc-read-ancestry.integration.test.ts；packages/db/src/queries/acl-grid.test.ts；packages/db/src/queries/acl-predicate.test.ts

- [ ] 1.2 `folder-grant-migration`：kb_folder_members 轉成資料夾授權、既有資料夾授權清理與量測、office 資料夾成員入口改讀寫授權、office.upsertGrant 的兩條檢查。（F6-7、F6-11）
  - 驗收：specs/knowledge-folder-grant-migration/spec.md
  - 測試：apps/web/server/routers/office/__tests__/office-folder-grants.integration.test.ts；packages/db/src/migration-rerunnable.test.ts；packages/db/src/queries/__tests__/folder-grant-migration.integration.test.ts；scripts/api-docs-current.test.ts

- [x] 1.3 `doc-read-grants`：資料夾授權（folder_grant）與文件本身給部門、群組、專案、公司的授權（record_grant_principal）成為文件的讀取來源；calculator 同步。（F6-2、F6-10）
  - 驗收：specs/knowledge-doc-read-grants/spec.md
  - 測試：apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts；packages/db/src/queries/__tests__/acl-frozen.test.ts；packages/db/src/queries/__tests__/doc-read-grants.integration.test.ts

- [ ] 1.4 `doc-owner-leg`：文件的擁有者腿只在擁有者在職且是所在區成員時成立；ownerLeft 用同一段 SQL；calculator 同步。（F19-1）
  - 驗收：specs/knowledge-doc-owner-leg/spec.md
  - 測試：apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts；packages/db/src/queries/__tests__/doc-owner-leg.integration.test.ts

- [ ] 1.5 `doc-write-grants`：文件寫入加授權腿（給人、文件本身的部門與群組、資料夾 write 授權），照機密等級；鎖內重判；calculator 同步。（F12-1）
  - 驗收：specs/knowledge-doc-write-grants/spec.md
  - 測試：apps/web/server/lib/kb/__tests__/kb-acl-differential.integration.test.ts；packages/db/src/queries/__tests__/doc-write-grants.integration.test.ts；packages/db/src/queries/acl-grid.test.ts

- [ ] 1.6 `doc-browse`：document.get、document.listTree、document.listFolder（篩選、排序、游標、total、can.edit、can.setOwner、平鋪）；office.kbFolderTree 不動。（F6-6、F6-9）
  - 驗收：specs/knowledge-doc-browse/spec.md
  - 測試：apps/web/server/routers/__tests__/document-browse.integration.test.ts；scripts/api-docs-current.test.ts

- [ ] 1.7 `owner-transfer`：transferOwnerTx 與 ownerCandidateSql：鎖、鎖內重判、整批全有全無、重送只寫一筆稽核；個人區先拒絕（D11）。（F19-2）
  - 驗收：specs/knowledge-owner-transfer/spec.md
  - 測試：packages/db/src/queries/__tests__/transfer-owner.integration.test.ts（docs/ 底下沒有測試目錄，照 rules.md 放既有目錄）
