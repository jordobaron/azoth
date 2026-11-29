# The data of Azoth

- The data that goes with a notes folder, such as the creation times, the
  settings and the data of the books, is JSON in its `.azoth` folder,
  through `folderdata` and `bookdata`. Thus a sync tool copies it with the
  notes.
- Only the state of the device, the recent folders and the tabs, is in
  SQLite, through `state`.
- `README.md` lists each file, and the folder of the SQLite state.
- Azoth was called Wyrd. The code with the name Wyrd moves the state of
  Wyrd to Azoth.
